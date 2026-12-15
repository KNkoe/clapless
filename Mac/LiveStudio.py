"""Render the portrait studio with camera-projected scenery and optical defocus.

Blender -b --factory-startup -P LiveStudio.py -- output.png options.json
The painted surfaces are designed for this locked camera, not a walk-through.
"""
import json
import math
from pathlib import Path
import sys

import bpy

output, config = sys.argv[sys.argv.index("--") + 1:]
opts = json.loads(Path(config).read_text())
width, height = opts.get("size", [1080, 1920])
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
scene.render.engine = "CYCLES"
scene.render.resolution_x, scene.render.resolution_y = width, height
scene.render.resolution_percentage = 100
scene.render.image_settings.color_mode = "RGB"
scene.view_settings.view_transform = "Standard"
scene.cycles.samples = opts.get("studio_samples", 48)
scene.cycles.max_bounces = 0
scene.cycles.use_denoising = True

plate = bpy.data.images.load(str(Path(__file__).with_name("StudioPlate.png")))
plate.pack()
material = bpy.data.materials.new("Studio photography")
material.use_nodes = True
nodes = material.node_tree.nodes
nodes.clear()
texture = nodes.new("ShaderNodeTexImage")
texture.image = plate
texture.extension = "EXTEND"
texture.location = (-540, 0)
emission = nodes.new("ShaderNodeEmission")
emission.location = (-180, 0)
emission.inputs["Strength"].default_value = 0.9
links = material.node_tree.links
links.new(texture.outputs["Color"], emission.inputs["Color"])
links.new(emission.outputs[0], nodes.new("ShaderNodeOutputMaterial").inputs["Surface"])

bpy.ops.object.camera_add(rotation=(math.pi/2, 0, 0))
scene.camera = bpy.context.object
lens = scene.camera.data
lens.lens, lens.sensor_fit = 50, "HORIZONTAL"
lens.dof.use_dof = True
lens.dof.focus_distance = 1.05
lens.dof.aperture_fstop = opts.get("studio_fstop", 4.2)
lens.dof.aperture_blades = 9
# Align the desk and monitors to the recording’s eye line. Pass the exact
# camera transform to the animation pass so steam and displays stay registered.
overscan = 1.080
lens.shift_x = .036
lens.shift_y = max(-.065, min(.065, (opts.get("eye_row", 650) - height*.37) / width))
span = lens.sensor_width / lens.lens * overscan
Path(output).with_suffix(".camera.json").write_text(json.dumps({
    "scale": width * overscan / 941,
    "shift": width * lens.shift_y, "horizontal": width * lens.shift_x,
}))

def surface(name, points):
    """Project reference pixels onto depth surfaces in metres from the lens."""
    uv = [(x / 941, 1 - y / 1672) for x, y, depth in points]
    vertices = [((u-.5)*span*d, d, (v-.5)*span*d*1672/941)
                for (u,v), (_,_,d) in zip(uv, points)]
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(vertices, [], [list(reversed(range(len(vertices))))])
    layer = mesh.uv_layers.new()
    for loop in mesh.loops:
        layer.data[loop.index].uv = uv[loop.vertex_index]
    mesh.materials.append(material)
    scene.collection.objects.link(bpy.data.objects.new(name, mesh))

surface("Acoustic wall and gallery monitors",
        [(-60,-60,5), (1000,-60,5), (1000,1740,5), (-60,1740,5)])
surface("Softbox and camera rig",
        [(-15,102,2.3),(279,102,2.3),(360,172,2.3),(369,280,2.3),
         (343,395,2.3),(253,501,2.3),(143,504,2.3),(141,710,2.3),
         (229,960,2.3),(-15,1044,2.3)])
surface("Coffee on the walnut desk",
        [(490,602,2.7),(750,562,2.7),(965,560,2.7),(965,798,2.7),(490,620,2.7)])
scene.render.filepath = output
if opts.get("save_blend"):
    bpy.ops.wm.save_as_mainfile(filepath=str(Path(output).with_suffix(".blend")))
bpy.ops.render.render(write_still=True)
