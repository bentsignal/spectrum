"""Spectrum's app icon artwork as a Blender scene.

A beam of light enters from the left edge and spreads into its spectrum over
a deep starfield. Everything is emission seen by an orthographic camera, so
the scene renders sharp at any size.

    Blender -b --factory-startup -P assets/branding/source/spectrum-mark.py -- \
        <output-directory> [size] [dev]

Writes spectrum-mark.png (full-bleed color art), spectrum-mark-mono.png (a
white luminance mask for the Clear and Tinted styles), and spectrum-mark.blend.
With `dev`, the beam burns amber and red for Spectrum Dev, and the files are
named spectrum-dev-mark*.
"""

import math
import os
import random
import sys

import bpy
import bmesh
import numpy as np

args = sys.argv[sys.argv.index("--") + 1 :] if "--" in sys.argv else []
OUTPUT = os.path.abspath(args[0] if args else ".")
SIZE = int(args[1]) if len(args) > 1 else 2048
DEV = len(args) > 2 and args[2] == "dev"
NAME = "spectrum-dev-mark" if DEV else "spectrum-mark"
SAMPLES = 96

# The beam, in the plane's coordinates (the frame spans -1..1 on both axes).
ORIGIN = (-1.06, 0.46)
TOWARD = (1.0, -0.16)
HALF_WIDTH_AT_ORIGIN = 0.016
SPREAD = 0.14  # half-width gained per unit along the beam
BACKGROUND = (0.0, 0.0039, 0.0196)  # the icon's fill, sRGB 0/1/5
STAR_SEED = 7

direction = (TOWARD[0] - ORIGIN[0], TOWARD[1] - ORIGIN[1])
length = math.hypot(*direction)
DIR = (direction[0] / length, direction[1] / length)


def srgb_to_linear(c):
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def reset_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.samples = SAMPLES
    scene.cycles.use_denoising = False
    scene.cycles.device = "CPU"
    scene.render.resolution_x = SIZE
    scene.render.resolution_y = SIZE
    scene.render.resolution_percentage = 100
    scene.render.film_transparent = False
    scene.view_settings.view_transform = "Standard"
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_mode = "RGB"
    scene.render.image_settings.color_depth = "8"
    world = bpy.data.worlds.new("Black")
    world.color = (0, 0, 0)
    scene.world = world
    return scene


def camera(scene):
    data = bpy.data.cameras.new("Camera")
    data.type = "ORTHO"
    data.ortho_scale = 2.0
    obj = bpy.data.objects.new("Camera", data)
    obj.location = (0, 0, 5)
    scene.collection.objects.link(obj)
    scene.camera = obj


class Nodes:
    """Small helpers for building shader math."""

    def __init__(self, tree):
        self.tree = tree
        self.n = tree.nodes
        self.link = tree.links.new

    def math(self, op, a, b=None, clamp=False):
        node = self.n.new("ShaderNodeMath")
        node.operation = op
        node.use_clamp = clamp
        for socket, value in zip(node.inputs, (a, b)):
            if value is None:
                continue
            if isinstance(value, (int, float)):
                socket.default_value = value
            else:
                self.link(value, socket)
        return node.outputs[0]

    def add(self, a, b):
        return self.math("ADD", a, b)

    def mul(self, a, b):
        return self.math("MULTIPLY", a, b)

    def gaussian(self, x, sigma):
        # exp(-x^2 / (2 sigma^2))
        sq = self.mul(x, x)
        return self.math("EXPONENT", self.mul(sq, -1.0 / (2 * sigma * sigma)))

    def smoothstep(self, x, low, high):
        node = self.n.new("ShaderNodeMapRange")
        node.interpolation_type = "SMOOTHSTEP"
        self.link(x, node.inputs["Value"])
        node.inputs["From Min"].default_value = low
        node.inputs["From Max"].default_value = high
        return node.outputs["Result"]

    def ramp(self, factor, stops):
        node = self.n.new("ShaderNodeValToRGB")
        elements = node.color_ramp.elements
        while len(elements) < len(stops):
            elements.new(0.5)
        for element, (position, color) in zip(elements, stops):
            element.position = position
            element.color = (*[srgb_to_linear(c) for c in color], 1.0)
        node.color_ramp.interpolation = "B_SPLINE"
        self.link(factor, node.inputs[0])
        return node.outputs[0]

    def scale_color(self, color, value):
        node = self.n.new("ShaderNodeVectorMath")
        node.operation = "SCALE"
        self.link(color, node.inputs[0])
        if isinstance(value, (int, float)):
            node.inputs["Scale"].default_value = value
        else:
            self.link(value, node.inputs["Scale"])
        return node.outputs[0]

    def add_color(self, a, b):
        node = self.n.new("ShaderNodeVectorMath")
        node.operation = "ADD"
        self.link(a, node.inputs[0])
        self.link(b, node.inputs[1])
        return node.outputs[0]

    def mix_color(self, a, b, factor):
        node = self.n.new("ShaderNodeMix")
        node.data_type = "RGBA"
        self.link(factor, node.inputs["Factor"])
        self.link(a, node.inputs["A"])
        self.link(b, node.inputs["B"])
        return node.outputs["Result"]

    def rgb(self, color, linear=False):
        node = self.n.new("ShaderNodeRGB")
        value = color if linear else [srgb_to_linear(c) for c in color]
        node.outputs[0].default_value = (*value, 1.0)
        return node.outputs[0]


STOPS = [
    (0.00, (0.62, 0.10, 0.88)),
    (0.24, (0.86, 0.40, 1.00)),
    (0.44, (0.96, 0.86, 1.00)),
    (0.56, (0.58, 0.96, 1.00)),
    (0.72, (0.00, 0.72, 1.00)),
    (1.00, (0.12, 0.22, 1.00)),
]
# Spectrum Dev: crimson above, through gold, to orange below.
DEV_STOPS = [
    (0.00, (0.85, 0.08, 0.25)),
    (0.24, (1.00, 0.35, 0.30)),
    (0.44, (1.00, 0.92, 0.75)),
    (0.56, (1.00, 0.88, 0.40)),
    (0.72, (1.00, 0.60, 0.05)),
    (1.00, (0.95, 0.30, 0.02)),
]


def beam_material():
    """The background, the beam, and its glow, as one emission shader."""
    material = bpy.data.materials.new("Beam")
    material.use_nodes = True
    tree = material.node_tree
    tree.nodes.clear()
    k = Nodes(tree)

    coords = k.n.new("ShaderNodeTexCoord").outputs["Object"]
    split = k.n.new("ShaderNodeSeparateXYZ")
    k.link(coords, split.inputs[0])
    rx = k.add(split.outputs["X"], -ORIGIN[0])
    ry = k.add(split.outputs["Y"], -ORIGIN[1])

    # Distance along the beam, and signed distance across it (negative above).
    along = k.add(k.mul(rx, DIR[0]), k.mul(ry, DIR[1]))
    across = k.add(k.mul(rx, DIR[1]), k.mul(ry, -DIR[0]))
    ahead = k.math("MAXIMUM", along, 0.0)
    half_width = k.add(k.mul(ahead, SPREAD), HALF_WIDTH_AT_ORIGIN)
    u = k.math("DIVIDE", across, half_width)

    # Spectrum across the beam: magenta above, through white, to blue below.
    hue = k.math("ADD", k.mul(u, 0.5), 0.5, clamp=True)
    spectrum = k.ramp(hue, DEV_STOPS if DEV else STOPS)
    # Near the source the beam is white-hot; it separates as it travels.
    whiteness = k.mul(k.math("EXPONENT", k.mul(ahead, -3.0)), 0.85)
    core_color = k.mix_color(spectrum, k.rgb((1.0, 0.97, 1.0)), whiteness)

    # Brightness falls off across the beam and gently along it.
    fade = k.math("DIVIDE", 1.0, k.add(k.mul(ahead, 0.55), 1.0))
    starts = k.smoothstep(along, -0.02, 0.12)
    body = k.mul(k.mul(k.gaussian(u, 0.44), fade), starts)
    core_fade = k.math("EXPONENT", k.mul(ahead, -1.1))
    core = k.mul(k.gaussian(u, 0.07), k.mul(core_fade, 1.2))
    beam = k.add_color(
        k.scale_color(core_color, k.mul(body, 1.6)),
        k.scale_color(k.rgb((1.0, 0.98, 1.0)), k.mul(core, starts)),
    )

    # A wide coloured halo, and a hot flare where the light enters.
    halo = k.scale_color(
        spectrum, k.mul(k.mul(k.gaussian(u, 1.05), fade), k.mul(starts, 0.09))
    )
    distance = k.math(
        "SQRT", k.add(k.mul(rx, rx), k.mul(ry, ry))
    )
    flare = k.scale_color(
        k.rgb((0.90, 0.82, 1.0)), k.mul(k.math("EXPONENT", k.mul(distance, -22.0)), 2.2)
    )

    # A faint violet haze over the deep background.
    noise = k.n.new("ShaderNodeTexNoise")
    noise.inputs["Scale"].default_value = 1.6
    noise.inputs["Detail"].default_value = 3.0
    k.link(coords, noise.inputs["Vector"])
    haze = k.scale_color(
        k.rgb((0.30, 0.10, 0.85)),
        k.mul(k.math("POWER", noise.outputs["Fac"], 3.0), 0.035),
    )
    background = k.add_color(k.rgb(BACKGROUND), haze)

    total = k.add_color(k.add_color(k.add_color(beam, halo), flare), background)
    emission = k.n.new("ShaderNodeEmission")
    k.link(total, emission.inputs["Color"])
    emission.inputs["Strength"].default_value = 1.0
    output = k.n.new("ShaderNodeOutputMaterial")
    k.link(emission.outputs[0], output.inputs["Surface"])
    return material


def plane(scene, name, material, z=0.0, size=2.2):
    mesh = bpy.data.meshes.new(name)
    h = size / 2
    mesh.from_pydata([(-h, -h, z), (h, -h, z), (h, h, z), (-h, h, z)], [], [(0, 1, 2, 3)])
    obj = bpy.data.objects.new(name, mesh)
    obj.data.materials.append(material)
    scene.collection.objects.link(obj)
    return obj


def beam_point(along, across):
    """A point at a distance along the beam and an offset across it."""
    return (
        ORIGIN[0] + DIR[0] * along + DIR[1] * across,
        ORIGIN[1] + DIR[1] * along - DIR[0] * across,
    )


def dots():
    """Stars over the frame, and glittering dust shed by the beam."""
    rng = random.Random(STAR_SEED)
    pixel = 2.0 / 1024  # dot sizes are set for a 1024-pixel icon
    found = []
    for _ in range(420):
        x, y = rng.uniform(-1, 1), rng.uniform(-1, 1)
        tint = rng.choice([(0.55, 0.6, 1.0), (0.7, 0.5, 1.0), (0.9, 0.9, 1.0), (0.4, 0.7, 1.0)])
        bright = rng.uniform(0.015, 0.09) * (3.0 if rng.random() < 0.04 else 1.0)
        found.append((x, y, rng.uniform(0.6, 1.3) * pixel, tint, bright))
    for _ in range(380):
        along = rng.uniform(0.0, 1.0) ** 1.8 * 1.3 + 0.03
        width = HALF_WIDTH_AT_ORIGIN + SPREAD * along
        across = rng.gauss(-0.55, 0.7) * width * 1.6
        x, y = beam_point(along, across)
        u = across / width
        tint = (0.95, 0.75, 1.0) if u < -0.2 else (0.75, 0.95, 1.0) if u > 0.3 else (1, 1, 1)
        bright = rng.uniform(0.15, 0.8) * (3.0 if rng.random() < 0.04 else 1.0) / (1 + 2 * along)
        found.append((x, y, rng.uniform(0.6, 1.5) * pixel, tint, bright))
    return found


def dot_object(scene):
    mesh = bpy.data.meshes.new("Dots")
    bm = bmesh.new()
    colors = bm.loops.layers.float_color.new("Glow")
    for x, y, radius, tint, bright in dots():
        ring = [
            bm.verts.new((x + radius * math.cos(a), y + radius * math.sin(a), 0.01))
            for a in (i * math.tau / 10 for i in range(10))
        ]
        face = bm.faces.new(ring)
        glow = [srgb_to_linear(c) * bright * 4 for c in tint]
        for loop in face.loops:
            loop[colors] = (*glow, 1.0)
    bm.to_mesh(mesh)
    bm.free()

    material = bpy.data.materials.new("Dots")
    material.use_nodes = True
    tree = material.node_tree
    tree.nodes.clear()
    attribute = tree.nodes.new("ShaderNodeAttribute")
    attribute.attribute_name = "Glow"
    emission = tree.nodes.new("ShaderNodeEmission")
    transparent = tree.nodes.new("ShaderNodeBsdfTransparent")
    add = tree.nodes.new("ShaderNodeAddShader")
    output = tree.nodes.new("ShaderNodeOutputMaterial")
    tree.links.new(attribute.outputs["Color"], emission.inputs["Color"])
    tree.links.new(emission.outputs[0], add.inputs[0])
    tree.links.new(transparent.outputs[0], add.inputs[1])
    tree.links.new(add.outputs[0], output.inputs["Surface"])

    obj = bpy.data.objects.new("Dots", mesh)
    obj.data.materials.append(material)
    scene.collection.objects.link(obj)


def compositor(scene):
    tree = bpy.data.node_groups.new("Glow", "CompositorNodeTree")
    tree.interface.new_socket("Image", in_out="OUTPUT", socket_type="NodeSocketColor")
    layers = tree.nodes.new("CompositorNodeRLayers")
    bloom = tree.nodes.new("CompositorNodeGlare")
    bloom.inputs["Type"].default_value = "Bloom"
    bloom.inputs["Quality"].default_value = "High"
    bloom.inputs["Threshold"].default_value = 0.5
    bloom.inputs["Strength"].default_value = 0.45
    bloom.inputs["Size"].default_value = 0.6
    stars = tree.nodes.new("CompositorNodeGlare")
    stars.inputs["Type"].default_value = "Streaks"
    stars.inputs["Quality"].default_value = "High"
    stars.inputs["Threshold"].default_value = 4.0
    stars.inputs["Strength"].default_value = 0.25
    stars.inputs["Streaks"].default_value = 4
    stars.inputs["Streaks Angle"].default_value = math.radians(45)
    stars.inputs["Fade"].default_value = 0.86
    out = tree.nodes.new("NodeGroupOutput")
    tree.links.new(layers.outputs["Image"], bloom.inputs["Image"])
    tree.links.new(bloom.outputs["Image"], stars.inputs["Image"])
    tree.links.new(stars.outputs["Image"], out.inputs[0])
    scene.compositing_node_group = tree


def mono_from(color_path, mono_path):
    """White luminance mask: the beam and dust, without the background."""
    image = bpy.data.images.load(color_path)
    w, h = image.size
    px = np.array(image.pixels[:], dtype=np.float32).reshape(h, w, 4)
    luma = 0.2126 * px[..., 0] + 0.7152 * px[..., 1] + 0.0722 * px[..., 2]
    floor = float(np.percentile(luma, 60))
    alpha = np.clip((luma - floor) / (1.0 - floor), 0.0, 1.0) ** 0.8
    out = np.ones_like(px)
    out[..., 3] = alpha
    mono = bpy.data.images.new("mono", w, h, alpha=True, float_buffer=False)
    mono.pixels[:] = out.ravel()
    mono.filepath_raw = mono_path
    mono.file_format = "PNG"
    mono.save()


def main():
    os.makedirs(OUTPUT, exist_ok=True)
    scene = reset_scene()
    camera(scene)
    plane(scene, "Beam", beam_material())
    dot_object(scene)
    compositor(scene)
    color_path = os.path.join(OUTPUT, f"{NAME}.png")
    scene.render.filepath = color_path
    bpy.ops.render.render(write_still=True)
    mono_from(color_path, os.path.join(OUTPUT, f"{NAME}-mono.png"))
    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUTPUT, f"{NAME}.blend"))


main()
