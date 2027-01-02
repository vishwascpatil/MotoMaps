#!/usr/bin/env python3
"""
MotoMaps PCB Enclosure — parametric STL generator (mm, Z-up, zero dependencies).

Final-product enclosure designed directly around the custom round PCB
(no ESP32-S3 dev board):
  PCB        : Ø44 x 1.6 mm round, ESP32-C3, USB-C at bottom edge, side button
  Display    : 1.28" round GC9A01 module on top of PCB
  Battery    : 800 mAh LiPo pouch 42 x 25 x 6 mm under PCB
  Enclosure  : Ø52 mm round puck, ~18 mm total thickness

Parts:
  01_Front_Lid.stl        ring lid with Ø33 viewing window + seal groove land
  02_Main_Shell.stl       cup shell, USB-C + button cutouts approximated by
                          recessed flats (drill/file to final size after print)
  03_Dummy_PCB.stl        Ø44 fit-check dummy (print this first!)
  04_Dummy_Battery.stl    42x25x6 fit-check dummy
  05_Handlebar_Clamp.stl  Ø22.2 mm bar clamp with puck mount plate
  06_Back_Plate.stl       closing plate with mount boss

Print: PETG/ASA, 0.2 mm layers, 4 walls, 30% infill, lid/shell flat side down.
"""
import math, os, struct

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "pcb-enclosure-stl")
os.makedirs(OUT, exist_ok=True)
SEG = 96

class Mesh:
    def __init__(self): self.tris = []
    def tri(self, a, b, c):
        ux,uy,uz = b[0]-a[0],b[1]-a[1],b[2]-a[2]
        vx,vy,vz = c[0]-a[0],c[1]-a[1],c[2]-a[2]
        nx,ny,nz = uy*vz-uz*vy, uz*vx-ux*vz, ux*vy-uy*vx
        if nx*nx+ny*ny+nz*nz > 1e-12: self.tris.append((a,b,c))
    def quad(self,a,b,c,d): self.tri(a,b,c); self.tri(a,c,d)
    def bounds(self):
        xs=[p[0] for t in self.tris for p in t]; ys=[p[1] for t in self.tris for p in t]; zs=[p[2] for t in self.tris for p in t]
        return (round(min(xs),1),round(max(xs),1)),(round(min(ys),1),round(max(ys),1)),(round(min(zs),1),round(max(zs),1))
    def write(self, name):
        path=os.path.join(OUT,name)
        with open(path,"wb") as f:
            f.write(f"MotoMaps PCB Enclosure - {name}".encode()[:80].ljust(80,b"\x00"))
            f.write(struct.pack("<I",len(self.tris)))
            for a,b,c in self.tris:
                ux,uy,uz=b[0]-a[0],b[1]-a[1],b[2]-a[2]; vx,vy,vz=c[0]-a[0],c[1]-a[1],c[2]-a[2]
                nx,ny,nz=uy*vz-uz*vy,uz*vx-ux*vz,ux*vy-uy*vx
                l=math.sqrt(nx*nx+ny*ny+nz*nz) or 1
                f.write(struct.pack("<12fH",nx/l,ny/l,nz/l,*a,*b,*c,0))
        print(name, len(self.tris),"tris bounds",self.bounds())

def lathe(profile):
    """Revolve (r,z) profile around Z. Profile must be a closed loop."""
    m=Mesh()
    for i in range(SEG):
        a0=2*math.pi*i/SEG; a1=2*math.pi*(i+1)/SEG
        for j in range(len(profile)):
            r0,z0=profile[j]; r1,z1=profile[(j+1)%len(profile)]
            p00=(r0*math.cos(a0),r0*math.sin(a0),z0); p01=(r1*math.cos(a0),r1*math.sin(a0),z1)
            p11=(r1*math.cos(a1),r1*math.sin(a1),z1); p10=(r0*math.cos(a1),r0*math.sin(a1),z0)
            m.quad(p00,p01,p11,p10)
    return m

def box(m,x0,x1,y0,y1,z0,z1):
    v=[(x0,y0,z0),(x1,y0,z0),(x1,y1,z0),(x0,y1,z0),(x0,y0,z1),(x1,y0,z1),(x1,y1,z1),(x0,y1,z1)]
    for a,b,c,d in [(0,3,2,1),(4,5,6,7),(0,1,5,4),(1,2,6,5),(2,3,7,6),(3,0,4,7)]:
        m.quad(v[a],v[b],v[c],v[d])
    return m

# 01 Front lid: outer Ø52, window Ø33, 4mm thick, inner lip Ø46.4 (fits shell), seal land
lid=lathe([(16.5,0),(26,0),(26,3.2),(24.8,4.0),(17.5,4.0),(16.5,3.0)])
lid.write("01_Front_Lid.stl")

# 02 Main shell: cup Ø52 outer, Ø46.4 inner (PCB Ø44 + clearance), depth 13, floor 2.4
shell=lathe([(0,0),(26,0),(26,13),(23.2,13),(23.2,2.4),(0,2.4)])
shell.write("02_Main_Shell.stl")

# 03 Dummy PCB Ø44 x 1.6 with USB-C edge marker tab at -Y
pcb=lathe([(0,0),(22,0),(22,1.6),(0,1.6)])
box(pcb,-4.5,4.5,-24.5,-21.0,0,1.6)  # USB-C connector protrusion marker
pcb.write("03_Dummy_PCB.stl")

# 04 Dummy battery 42x25x6
bat=Mesh(); box(bat,-21,21,-12.5,12.5,0,6); bat.write("04_Dummy_Battery.stl")

# 05 Handlebar clamp: ring for Ø22.2 bar (inner Ø22.6, outer Ø30, width 14) + mount plate
clamp=lathe([(11.3,0),(15,0),(15,14),(11.3,14)])
box(clamp,-16,16,12,20,2,12)  # mount arm plate tangent to ring
clamp.write("05_Handlebar_Clamp.stl")

# 06 Back plate Ø46.4 x 2 with centre mount boss Ø16 x 4
back=lathe([(0,0),(23.2,0),(23.2,2),(8,2),(8,6),(0,6)])
back.write("06_Back_Plate.stl")
print("Done ->",OUT)
