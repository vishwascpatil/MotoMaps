// Synthesizes a crisp mechanical plastic "snap-click" sound via Web Audio API
// (zero audio files needed) when placing/snapping components in the 3D viewer.
let audioCtx: AudioContext | null = null;

export function playSnapClick(pitch: 'soft' | 'snap' | 'lid' = 'snap'): void {
  try {
    const Ctx = window.AudioContext || (window as unknown as { webkitAudioContext: typeof AudioContext }).webkitAudioContext;
    if (!Ctx) return;
    if (!audioCtx) audioCtx = new Ctx();
    if (audioCtx.state === 'suspended') {
      void audioCtx.resume();
    }

    const now = audioCtx.currentTime;
    const baseFreq = pitch === 'lid' ? 1150 : pitch === 'snap' ? 1680 : 2100;
    const dur = pitch === 'lid' ? 0.055 : 0.036;

    // 1. Short crisp plastic impulse click (filtered noise burst)
    const bufLen = Math.floor(audioCtx.sampleRate * dur);
    const buf = audioCtx.createBuffer(1, bufLen, audioCtx.sampleRate);
    const data = buf.getChannelData(0);
    for (let i = 0; i < bufLen; i++) {
      data[i] = (Math.random() * 2 - 1) * Math.exp(-i / (bufLen * 0.14));
    }
    const noise = audioCtx.createBufferSource();
    noise.buffer = buf;

    const filter = audioCtx.createBiquadFilter();
    filter.type = 'bandpass';
    filter.frequency.setValueAtTime(baseFreq, now);
    filter.Q.setValueAtTime(3.2, now);

    const gain = audioCtx.createGain();
    gain.gain.setValueAtTime(pitch === 'lid' ? 0.42 : 0.32, now);
    gain.gain.exponentialRampToValueAtTime(0.001, now + dur);

    noise.connect(filter).connect(gain).connect(audioCtx.destination);
    noise.start(now);

    // 2. Tiny resonant latch "tock"
    const osc = audioCtx.createOscillator();
    osc.type = 'triangle';
    osc.frequency.setValueAtTime(pitch === 'lid' ? 420 : 580, now);
    osc.frequency.exponentialRampToValueAtTime(160, now + 0.024);

    const og = audioCtx.createGain();
    og.gain.setValueAtTime(pitch === 'lid' ? 0.24 : 0.16, now);
    og.gain.exponentialRampToValueAtTime(0.001, now + 0.026);

    osc.connect(og).connect(audioCtx.destination);
    osc.start(now);
    osc.stop(now + 0.028);
  } catch {
    // Audio blocked or unsupported — silently ignore
  }
}
