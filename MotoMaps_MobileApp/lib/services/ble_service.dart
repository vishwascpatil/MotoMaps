import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'map_frame_encoder.dart';

class BleNavService extends ChangeNotifier {
  static final Guid serviceUuid = Guid('7d800001-4a1c-4f2b-9b63-6d6f746f6d61');
  static final Guid rxCharUuid = Guid('7d800002-4a1c-4f2b-9b63-6d6f746f6d61');
  static final Guid txCharUuid = Guid('7d800003-4a1c-4f2b-9b63-6d6f746f6d61');

  static const int _opFrameBegin = 0x01;
  static const int _opFrameData = 0x02;
  static const int _opFrameEnd = 0x03;
  static const int _opModeCmd = 0x04;

  static const int modeWait = 0;
  static const int modeLive = 1;
  static const int modeDemo = 2;

  BluetoothDevice? _device;
  BluetoothCharacteristic? _rxChar;
  StreamSubscription<BluetoothConnectionState>? _connSub;
  StreamSubscription<List<int>>? _notifySub;

  bool isScanning = false;
  bool isConnected = false;
  bool isSending = false;
  bool deviceDemoMode = false;
  String statusMessage = 'Disconnected';
  String connectedDeviceName = '';
  int negotiatedMtu = 23;
  int lastFrameBytes = 0;
  int lastTransferMs = 0;
  int framesAcked = 0;
  int _frameSeq = 1;
  int _lastStatsNotifyMs = 0;
  Completer<bool>? _ackWaiter;
  VoidCallback? onReadyForNextFrame;

  Future<void> scanAndConnect() async {
    if (isScanning || isConnected) return;
    isScanning = true;
    statusMessage = 'Scanning for MotoMaps...';
    notifyListeners();

    BluetoothDevice? found;
    StreamSubscription<List<ScanResult>>? scanSub;

    try {
      final adapterState = await FlutterBluePlus.adapterState.first;
      if (adapterState != BluetoothAdapterState.on) {
        statusMessage = 'Please turn on Bluetooth';
        isScanning = false;
        notifyListeners();
        return;
      }

      final completer = Completer<BluetoothDevice?>();
      scanSub = FlutterBluePlus.scanResults.listen((results) {
        for (final r in results) {
          final advName = r.advertisementData.advName;
          final platName = r.device.platformName;
          final hasService = r.advertisementData.serviceUuids.contains(serviceUuid);
          if (hasService ||
              advName.toLowerCase().contains('motomaps') ||
              platName.toLowerCase().contains('motomaps')) {
            if (!completer.isCompleted) {
              completer.complete(r.device);
            }
            break;
          }
        }
      });

      await FlutterBluePlus.startScan(
        timeout: const Duration(seconds: 10),
        androidScanMode: AndroidScanMode.lowLatency,
      );

      found = await completer.future.timeout(
        const Duration(seconds: 10),
        onTimeout: () => null,
      );
      await FlutterBluePlus.stopScan();
      await scanSub.cancel();
      scanSub = null;

      if (found == null) {
        statusMessage = 'MotoMaps not found nearby';
        isScanning = false;
        notifyListeners();
        return;
      }

      statusMessage = 'Connecting to MotoMaps...';
      notifyListeners();

      await found.connect(license: License.nonprofit, timeout: const Duration(seconds: 12));
      _device = found;

      _connSub?.cancel();
      _connSub = found.connectionState.listen((state) {
        if (state == BluetoothConnectionState.disconnected) {
          _handleDisconnected();
        }
      });

      if (!kIsWeb && Platform.isAndroid) {
        try {
          negotiatedMtu = await found.requestMtu(512);
        } catch (_) {
          negotiatedMtu = await found.mtu.first;
        }
        try {
          // Lock Android BLE to 11.25-15 ms intervals for low-latency live navigation frames.
          await found.requestConnectionPriority(
            connectionPriorityRequest: ConnectionPriority.high,
          );
        } catch (_) {}
      } else {
        negotiatedMtu = found.mtuNow;
      }

      final services = await found.discoverServices();
      BluetoothCharacteristic? rx;
      BluetoothCharacteristic? tx;
      for (final svc in services) {
        if (svc.uuid == serviceUuid) {
          for (final ch in svc.characteristics) {
            if (ch.uuid == rxCharUuid) rx = ch;
            if (ch.uuid == txCharUuid) tx = ch;
          }
        }
      }

      if (rx == null || tx == null) {
        statusMessage = 'BLE service mismatch on device';
        await found.disconnect();
        _handleDisconnected();
        return;
      }

      _rxChar = rx;
      connectedDeviceName = found.platformName.isNotEmpty ? found.platformName : 'MotoMaps';
      isConnected = true;
      isScanning = false;
      deviceDemoMode = false;
      statusMessage = 'Connected (MTU $negotiatedMtu)';

      await tx.setNotifyValue(true);
      _notifySub?.cancel();
      _notifySub = tx.onValueReceived.listen(_onNotify);

      notifyListeners();
    } catch (e) {
      await scanSub?.cancel();
      try {
        await FlutterBluePlus.stopScan();
      } catch (_) {}
      isScanning = false;
      statusMessage = 'BLE error: $e';
      notifyListeners();
    }
  }

  void _onNotify(List<int> data) {
    if (data.isEmpty) return;
    final status = data[0];
    if (status == 0x01) {
      framesAcked++;
      if (_ackWaiter != null && !_ackWaiter!.isCompleted) {
        _ackWaiter!.complete(true);
      }
    } else if (status == 0x02) {
      if (_ackWaiter != null && !_ackWaiter!.isCompleted) {
        _ackWaiter!.complete(false);
      }
    }
  }

  void _handleDisconnected() {
    _connSub?.cancel();
    _notifySub?.cancel();
    _device = null;
    _rxChar = null;
    isConnected = false;
    isScanning = false;
    isSending = false;
    deviceDemoMode = false;
    connectedDeviceName = '';
    statusMessage = 'Disconnected';
    if (_ackWaiter != null && !_ackWaiter!.isCompleted) {
      _ackWaiter!.complete(false);
    }
    notifyListeners();
  }

  Future<void> disconnect() async {
    final dev = _device;
    if (dev != null) {
      try {
        await dev.disconnect();
      } catch (_) {}
    }
    _handleDisconnected();
  }

  Future<void> sendModeCommand(int mode) async {
    final rx = _rxChar;
    if (!isConnected || rx == null) return;
    try {
      await rx.write([_opModeCmd, mode], withoutResponse: false);
      deviceDemoMode = (mode == modeDemo);
      statusMessage = mode == modeDemo ? 'Device Demo active' : 'Live BLE mode';
      notifyListeners();
    } catch (e) {
      statusMessage = 'Mode cmd failed: $e';
      notifyListeners();
    }
  }

  Future<bool> sendEncodedFrame(EncodedTftFrame frame) async {
    final rx = _rxChar;
    if (!isConnected || rx == null || isSending) return false;
    isSending = true;

    final sw = Stopwatch()..start();
    final frameId = _frameSeq++ & 0xFF;
    final data = frame.rleBytes;
    final totalLen = data.length;
    final crc = frame.crc16;

    try {
      // Check live MTU (iOS negotiates automatically after connect)
      final dev = _device;
      if (dev != null && dev.mtuNow > 23) {
        negotiatedMtu = dev.mtuNow;
      }
      final maxChunk = (negotiatedMtu - 7).clamp(16, 480);

      // 1. FRAME_BEGIN: [0x01, id, flags=0x01, totalLen u32 LE, crc16 u16 LE]
      final beginPkt = ByteData(9)
        ..setUint8(0, _opFrameBegin)
        ..setUint8(1, frameId)
        ..setUint8(2, 0x01)
        ..setUint32(3, totalLen, Endian.little)
        ..setUint16(7, crc, Endian.little);
      await rx.write(beginPkt.buffer.asUint8List(), withoutResponse: true);

      // 2. FRAME_DATA chunks: [0x02, id, offset u16 LE, payload...]
      int offset = 0;
      int pktCount = 0;
      while (offset < totalLen) {
        final end = (offset + maxChunk < totalLen) ? offset + maxChunk : totalLen;
        final chunkLen = end - offset;
        final pkt = Uint8List(4 + chunkLen);
        pkt[0] = _opFrameData;
        pkt[1] = frameId;
        pkt[2] = offset & 0xFF;
        pkt[3] = (offset >> 8) & 0xFF;
        pkt.setRange(4, 4 + chunkLen, data, offset);
        await rx.write(pkt, withoutResponse: true);
        offset = end;
        pktCount++;
        // Tiny breather only on very long transfers avoids saturating older Android TX queues
        if (pktCount % 10 == 0 && offset < totalLen) {
          await Future<void>.delayed(const Duration(milliseconds: 3));
        }
      }

      // 3. FRAME_END: brief ACK wait so one dropped notify never stalls live riding for ~0.5s
      _ackWaiter = Completer<bool>();
      await rx.write([_opFrameEnd, frameId], withoutResponse: true);
      final ok = await _ackWaiter!.future.timeout(
        const Duration(milliseconds: 180),
        onTimeout: () => false,
      );

      sw.stop();
      lastFrameBytes = totalLen;
      lastTransferMs = sw.elapsedMilliseconds;
      deviceDemoMode = false;
      final nextStatus = ok ? 'Live • ${(totalLen / 1024).toStringAsFixed(1)} KB' : 'Retry frame...';
      final statusChanged = nextStatus != statusMessage;
      statusMessage = nextStatus;
      isSending = false;

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      if (statusChanged || nowMs - _lastStatsNotifyMs >= 450) {
        _lastStatsNotifyMs = nowMs;
        notifyListeners();
      }
      onReadyForNextFrame?.call();
      return ok;
    } catch (e) {
      sw.stop();
      isSending = false;
      statusMessage = 'Send error: $e';
      notifyListeners();
      onReadyForNextFrame?.call();
      return false;
    }
  }

  @override
  void dispose() {
    _connSub?.cancel();
    _notifySub?.cancel();
    super.dispose();
  }
}
