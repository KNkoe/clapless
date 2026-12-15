"""Looping studio details for room_reel.py, using its numpy and Pillow environment."""
import json
import math
from pathlib import Path
import subprocess
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

plate, output = map(Path, sys.argv[1:3])
camera = json.loads(plate.with_suffix(".camera.json").read_text())
base = Image.open(plate).convert("RGB")
w, h = base.size
scale = camera["scale"]
frames = 240  # eight seconds at the compositor's native 30 fps
tau = math.tau


def project(x, y):
    return (round(w/2 - camera["horizontal"] + scale*(x-470.5)), round(h/2 + camera["shift"] + scale*(y-836)))


# Rotating Blue Marble, Adam Martin / NASA SVS, https://svs.gsfc.nasa.gov/3639
movie = subprocess.check_output([
    "ffmpeg", "-v", "error", "-i", str(Path(__file__).with_name("StudioEarth.mp4")),
    "-f", "rawvideo", "-pix_fmt", "rgb24", "-"
])
earth = np.frombuffer(movie, np.uint8).reshape(frames, 160, 160, 3)


def screen_map(left, right, top_left, top_right, bottom_left, bottom_right, size):
    """Inverse perspective map from a photographed display into its video buffer."""
    x0, y0 = project(left, min(top_left, top_right))
    x1, y1 = project(right, max(bottom_left, bottom_right))
    y, x = np.ogrid[:y1-y0, :x1-x0]
    f = x / (x1-x0)
    top = (top_left + (top_right-top_left)*f - min(top_left, top_right))*scale
    a, b = bottom_left-top_left, bottom_right-top_right
    height = a + (b-a)*f
    u = np.clip(size[0]*b*f/height, 0, size[0]-1).astype(int)
    v = (y-top)/(scale*height)
    mask = Image.fromarray(((v >= 0) & (v < 1)).astype('uint8')*255)
    rows = np.clip(v*size[1], 0, size[1]-1).astype(int)

    def draw(canvas, buffer):
        image = Image.fromarray(np.asarray(buffer)[rows, u])
        canvas.paste(image.filter(ImageFilter.GaussianBlur(scale*2.25)), (x0,y0), mask)
    return draw


wall = screen_map(643, 945, 257, 179, 528, 563, (300, 340))
monitor = screen_map(249, 416, 536, 532, 626, 622, (168, 90))
# One full page of invented render events scrolls past in each cycle.
terminal = Image.new("RGB", (300, 24*14), (11, 17, 26))
log = ImageDraw.Draw(terminal)
for n in range(24):
    event = ("compile shaders", "trace samples", "cache pass", "export frame")[n%4]
    log.text((6,n*14), f"[{n:02}]  {event}    {n*37:04}   done",
             fill=((85,181,170),(118,138,166),(199,153,107),(126,153,196))[n%4])


def screens(image, i, phase):
    panel = Image.new("RGB", (300,340), (12,19,31))
    d = ImageDraw.Draw(panel)
    d.rectangle((0,0,300,15), fill=(35,49,64))
    for j in range(3):
        d.ellipse((7+10*j,5,12+10*j,10), fill=(128,146,172))
    panel.paste(Image.fromarray((earth[i]*.75 + (10,15,23)).astype('uint8')), (61,18))
    for j in range(10):
        d.rectangle((9,26+j*14,28+10*math.sin(j+phase),30+j*14), fill=(47,72,95))
    for j in range(16):
        level = 21+14*math.sin(j*.48+3*phase)+7*math.cos(j*.37-7*phase)
        d.rectangle((228,26+j*9,228+level,29+j*9), fill=(54,117,139))
    d.rectangle((6,182,292,185), fill=(37,50,69))
    d.rectangle((6,182,6+286*i/frames,185), fill=(66,160,181))
    panel.paste(Image.fromarray(np.roll(np.asarray(terminal), -round(i*336/frames), axis=0)[:146]), (0,194))
    wall(image, panel)
    small = Image.new("RGB", (168,90), (10,16,25))
    d = ImageDraw.Draw(small)
    for j in range(32):
        amplitude = 8+22*(1+math.sin(.44*j+phase*6))*(.75+.25*math.sin(phase*11+j))
        d.rectangle((4+j*5,70-amplitude,6+j*5,70), fill=(56+3*j,135,177))
    monitor(image, small)


# Advect overlapping translucent wisps from the coffee surface. All temporal
# frequencies are integers so the last frame flows back into the first.
sx, sy = project(724, 400)
ex, ey = project(880, 587)
y, x = np.mgrid[0:ey-sy, 0:ex-sx].astype(np.float32)
height = 1-y/(ey-sy)
x = x/scale-78
fade = (1-height)**1.25 * np.minimum(height*20, 1)


def steam(image, phase):
    density = np.zeros_like(x)
    for j in range(5):
        flow = phase*(3+j%2) - height*9 + j*1.37
        center = (j-2)*6 + (4+24*height)*np.sin(flow) + 11*height*np.cos(2*flow+j)
        width = 3 + height*15 + 1.4*np.sin(flow*2)
        density += np.exp(-((x-center)/width)**2) * (.65+.35*np.cos(2*flow+x*.09))
    alpha = Image.fromarray(np.clip(58*density*fade, 0, 145).astype('uint8'))
    image.paste((221,226,233), (sx,sy,ex,ey), alpha.filter(ImageFilter.GaussianBlur(scale*1.4)))


with subprocess.Popen([
    "ffmpeg","-v","error","-y","-f","rawvideo","-pix_fmt","rgb24","-s",f"{w}x{h}",
    "-r","30","-i","-","-an","-c:v","libx264","-preset","veryfast","-crf","15",
    "-vf","scale=out_color_matrix=bt709,format=yuv420p","-colorspace","bt709",
    "-color_primaries","bt709","-color_trc","bt709","-movflags","+faststart",str(output)
], stdin=subprocess.PIPE) as encoder:
    for frame in range(frames):
        canvas = base.copy()
        phase = tau*frame/frames
        screens(canvas, frame, phase)
        steam(canvas, phase)
        encoder.stdin.write(canvas.tobytes())
    encoder.stdin.close()
    if encoder.wait():
        raise SystemExit("Could not encode the studio loop")
