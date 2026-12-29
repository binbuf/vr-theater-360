"""Blender 5.2 Cycles build. Layout units converted to metres at render time, Z up. See README.md."""
import random
import sys
from math import cos, sin, pi
from pathlib import Path

import bpy
from mathutils import Vector

CACHE = Path(__file__).resolve().parent / 'cache'
args = sys.argv[sys.argv.index('--') + 1:]
room = args[0]
if room not in ('theater', 'living', 'patio'):
    raise ValueError('Choose theater, living or patio')
width = int(args[1]) if len(args) > 1 else 8192
samples = int(args[2]) if len(args) > 2 else 48
# Keep the architecture compact (3.2 m villa ceiling), but size the
# occupied seats independently. Eye height is measured from the floor.
METRES = .8
EYE_HEIGHT = 1.65 if 'standing' in args else 1.26
output = room + ('-standing' if 'standing' in args else '')
random.seed(432)
rand = random.uniform
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
scene.render.engine = 'CYCLES'
prefs = bpy.context.preferences.addons['cycles'].preferences
if 'OPTIX' in {entry[0] for entry in prefs.get_device_types(bpy.context)}:
    prefs.compute_device_type = 'OPTIX'
    prefs.refresh_devices()
    for device in prefs.devices:
        device.use = device.type == 'OPTIX'
    if any(d.use for d in prefs.devices):
        scene.cycles.device = 'GPU'
scene.cycles.samples = samples
scene.cycles.use_denoising = True
scene.cycles.max_bounces = 5
scene.cycles.diffuse_bounces = 3
scene.cycles.transparent_max_bounces = 12
scene.cycles.sample_clamp_indirect = 5
scene.cycles.adaptive_threshold = .025
scene.render.resolution_x = width
scene.render.resolution_y = width // 2
scene.render.resolution_percentage = 100
scene.view_settings.look = 'AgX - Medium High Contrast'
scene.render.image_settings.file_format = 'JPEG'
scene.render.image_settings.quality = 97
scene.render.filepath = str(CACHE / (output + str(width) + '.jpg'))


def obj(data, loc, mat=None, name='Detail'):
    o = bpy.data.objects.new(name, data)
    scene.collection.objects.link(o)
    o.location = loc
    if mat:
        data.materials.append(mat)
    return o


def mesh(verts, faces, mat, loc=(0, 0, 0), bevel=0):
    data = bpy.data.meshes.new(mat.name)
    data.from_pydata(verts, [], faces)
    o = obj(data, loc, mat, mat.name)
    if bevel:
        b = o.modifiers.new('Soft edges', 'BEVEL')
        b.width = bevel
        b.segments = 6 if bevel > .02 else 3
        b.harden_normals = True
        o.modifiers.new('Normals', 'WEIGHTED_NORMAL')
    return o


def box(x, y, z, w, d, h, mat, bevel=0, angle=0):
    verts = [(a*w/2, b*d/2, c*h/2) for c in (-1, 1)
             for a, b in [(-1, -1), (1, -1), (1, 1), (-1, 1)]]
    faces = [(0, 3, 2, 1), (4, 5, 6, 7)] + [(i, (i+1)%4, (i+1)%4+4, i+4) for i in range(4)]
    o = mesh(verts, faces, mat, (x, y, z), bevel)
    o.rotation_euler.z = angle
    return o


def drum(x, y, z, r, h, mat, bevel=0, top=None, n=48):
    verts = [(a*cos(i*2*pi/n), a*sin(i*2*pi/n), c)
             for a, c in [(r, -h/2), (r if top is None else top, h/2)] for i in range(n)]
    faces = [(i, (i+1)%n, (i+1)%n+n, i+n) for i in range(n)]
    faces += [tuple(reversed(range(n))), tuple(range(n, n*2))]
    o = mesh(verts, faces, mat, (x, y, z), bevel)
    for p in list(o.data.polygons)[:n]:
        p.use_smooth = True
    return o


def nodes(m):
    return m.node_tree.nodes.new, m.node_tree.links.new


def material(name, rgb, rough=.5, metal=0, glow=0, tex=None, size=1, bump=0):
    m = bpy.data.materials.new(name)
    if not m.node_tree:
        m.use_nodes = True
    new, link = nodes(m)
    bs = m.node_tree.nodes.get('Principled BSDF').inputs
    bs['Base Color'].default_value = (*rgb, 1)
    bs['Roughness'].default_value = rough
    bs['Metallic'].default_value = metal
    if glow:
        bs['Emission Color'].default_value = (*rgb, 1)
        bs['Emission Strength'].default_value = glow
    if tex:
        coords = new('ShaderNodeTexCoord')
        mapping = new('ShaderNodeMapping')
        mapping.inputs['Scale'].default_value = (1/size,)*3
        mapping.inputs['Rotation'].default_value.z = pi/2
        link(coords.outputs['Object'], mapping.inputs[0])
        image = new('ShaderNodeTexImage')
        image.image = bpy.data.images.load(str(CACHE / (tex+'.jpg')), check_existing=True)
        image.projection = 'BOX'
        image.projection_blend = .1
        link(mapping.outputs[0], image.inputs[0])
        tint = new('ShaderNodeMixRGB')
        tint.blend_type = 'MULTIPLY'
        tint.inputs[0].default_value = 1
        tint.inputs[2].default_value = (*rgb, 1)
        link(image.outputs[0], tint.inputs[1])
        link(tint.outputs[0], bs['Base Color'])
    if bump:
        noise = new('ShaderNodeTexNoise')
        noise.inputs['Scale'].default_value = bump
        link(new('ShaderNodeTexCoord').outputs['Object'], noise.inputs[0])
        normal = new('ShaderNodeBump')
        normal.inputs['Strength'].default_value = .4
        normal.inputs['Distance'].default_value = .6/bump
        link(noise.outputs[0], normal.inputs['Height'])
        link(normal.outputs[0], bs['Normal'])
    return m


def light(loc, target, watts, size=1, color=(1, .52, .23), length=None, spot=0):
    data = bpy.data.lights.new('Practical', 'SPOT' if spot else 'AREA')
    data.energy = watts
    data.color = color
    if spot:
        data.spot_size = spot
        data.spot_blend = .75
        data.shadow_soft_size = size
    else:
        data.size = size
        if length:
            data.shape = 'RECTANGLE'
            data.size_y = length
    o = obj(data, loc)
    o.rotation_euler = (Vector(target)-Vector(loc)).to_track_quat('-Z', 'Y').to_euler()
    return o


models = {}


def prop(name, x, y, z, scale=1, angle=0):
    if name not in models:
        with bpy.data.libraries.load(str(CACHE / (name+'.blend'))) as (_, lib):
            # Tree libraries also contain the detached branch samples used by the node graph.
            lib.collections = [name + "_geometry_nodes" if name.startswith("island_tree") else name]
        models[name] = lib.collections[0]
        if name.startswith("island_tree"):
            for child in list(models[name].children):
                models[name].children.unlink(child)
    o = obj(None, (x, y, z), name=name)
    o.instance_type = 'COLLECTION'
    o.instance_collection = models[name]
    o.scale = (scale,)*3
    o.rotation_euler.z = angle
    return o


ink = material('Blackened steel', (.012, .013, .017), .32, .55)
black = material('Velvet', (.003, .004, .006), .9)
gold = material('Brushed bronze', (.64, .34, .13), .28, .84, bump=670)
oak = material('Oiled walnut', (1.2, .72, .43), .36, tex='american_walnut_veneer', size=2.4, bump=330)
stone = material('Honed stone', (.96, .99, 1.13), .36, tex='marble_01', size=5.5, bump=170)
silk = material('Ivory boucle', (2.3, 1.65, 1.09), .78, tex='rough_linen', size=.6, bump=400)
linen = material('Flax', (1.3, .86, .58), .72, tex='rough_linen', size=.5, bump=500)
wool = material('Rug', (.36, .32, .29), .94, bump=300)
white = material('Limewash', (.74, .68, .6), .81, bump=155)
warm = material('Amber LED', (1, .44, .13), glow=7)
diode = material('Light', (1, .67, .4), glow=17)
cool = (.46, .7, 1)
rust = material('Clay', (.44, .12, .045), .62, bump=370)
green = material('Sage', (.09, .14, .13), .8, bump=310)
leather = material('Cognac', (1.3, 1, .87), .43, tex='brown_leather', size=1, bump=500)


def screen(x, y, z, w, angle=0):
    h = w*9/16
    for depth, trim, mat in [(.07, .17, ink), (.025, .11, black), (0, 0, black)]:
        box(x+depth*sin(angle), y+depth*cos(angle), z, w+trim, .035, h+trim, mat, .008, -angle)
    light((x-.06*sin(angle), y-.06*cos(angle), z), (x-sin(angle), y-cos(angle), z),
          w*12, w, cool, h)


def downlight(x, y, z, power=48):
    drum(x, y, z, .066, .023, ink)
    drum(x, y, z-.013, .045, .004, diode)
    light((x, y, z-.04), (x, y, 0), power, .038, spot=1.43)


def candles(x, y, z):
    for dx, dy, h in [(0, 0, .16), (.112, -.03, .11), (.04, .1, .21)]:
        drum(x+dx, y+dy, z+h/2, .049, h, gold, .003)
        drum(x+dx, y+dy, z+h*.61, .05, h*.75, warm, .005)
        drum(x+dx, y+dy, z+h, .009, .032, diode, top=.001)
    light((x, y, z+.25), (x, y, z), 3, .12)


def theater():
    felt = material('Midnight acoustic fabric', (.019, .029, .05), .89, bump=380)
    carpet = material('Charcoal pile', (.025, .023, .029), .93, bump=230)
    box(0, .6, -.11, 8.6, 9.6, .22, carpet)
    box(0, .6, 4.28, 8.7, 9.6, .2, black)
    for s in (-1, 1):
        box(0, .6+4.68*s, 2.1, 8.6, .18, 4.25, oak)
        box(s*4.25, .6, 2.1, .16, 9.6, 4.25, black)
        box(s*3.82, .6, 3.99, .76, 9.5, .35, oak, .014)
        box(s*3.43, .6, 4.11, .017, 9.5, .035, warm)
        box(s*3.81, .6, 3.77, .8, 9.5, .085, ink, .012)
        box(s*3.43, .6, 3.79, .035, 9.5, .016, gold)
        light((s*3.36, .6, 4.07), (s*2.9, .6, 4.4), 95, .12, length=8.8)
        box(0, .6+s*4.18, 3.98, 6.9, .85, .46, oak, .013)
        box(0, .6+s*3.74, 4.09, 6.9, .02, .03, warm)
        for i in range(7):
            y = -3.38 + i*1.32
            box(s*4.09, y, 2.0, .15, 1.265, 3.65, oak, .012)
            box(s*3.99, y, 2.0, .12, .994, 3.43, felt, .042)
            box(s*3.945, y, 2.04, .045, .017, 3.4, gold)
            if i % 2 == 0:
                box(s*3.89, y, 2.14, .1, .16, 1.02, gold, .028)
                drum(s*3.79, y, 2.14, .037, .76, warm)
                for d in (-1, 1):
                    drum(s*3.79, y, 2.14+d*.41, .049, .08, gold, .008)
                    light((s*3.77, y, 2.14+d*.48), (s*3.98, y, 2.14+d*1.25),
                          27, .032, spot=1.18)
                light((s*3.77, y, 2.14), (s*4, y, 2.14), 6, .08, length=.74)
            downlight(s*3.57, y, 3.73, 22)
        box(s*3.98, .6, .12, .3, 9.2, .24, oak, .01)
        box(s*3.826, .6, .135, .015, 9.2, .018, warm)
        for i in range(13):
            box(s*(3.09+i*.085), 5, 1.92, .054, .22, 3.82, oak, .007)
        light((s*3.5, 4.61, .31), (s*3.5, 5, 1.6), 54, .1, spot=1.2)
        # Tower monitors and machined driver rings.
        x = s*3.29
        box(x, 4.37, .98, .39, .44, 1.44, ink, .044)
        for z, r in [(1.51, .062), (1.22, .135), (.88, .135), (.54, .135)]:
            for y, radius, m in [(4.142, r, gold), (4.133, r*.93, black), (4.126, r*.67, ink)]:
                drum(x, y, z, radius, .017, m, .004).rotation_euler.x = pi/2
    box(0, 5.16, 2, 6.2, .18, 4, felt)
    screen(0, 4.9, 2.06, 4.9)
    light((0, 5.02, 2.06), (0, 5.08, 2.06), 42, 5.96, cool, 3.48)
    box(0, 4.31, .13, 8.1, 1.55, .26, oak, .024)
    box(0, 4.3, .26, 8.08, 1.55, .05, carpet, .016)
    box(0, 3.53, .176, 8.04, .022, .017, warm)
    light((0, 3.49, .18), (0, 3.32, 0), 12, 7.7, length=.025)
    box(0, .6, 4.12, 6.44, 7.08, .09, felt, .03)
    for i in range(560):
        drum(rand(-3.12, 3.12), rand(-2.88, 4.08), 4.073, rand(.002, .009), .005, diode, n=6)
    light((0, .3, 3.96), (0, .3, 0), 90, 4, cool, 5)
    for i in range(6):
        box(-3.25+1.3*i, -3.87, 2.04, 1.24, .2, 3.45, felt, .045)
    for x in (-3, 0, 3):
        downlight(x, -3.45, 3.75)
    box(0, -1.77, 3.64, .66, .69, .26, ink, .065)
    drum(0, -1.77, 3.92, .075, .32, gold)
    drum(0, -1.42, 3.64, .095, .06, ink).rotation_euler.x = pi/2
    drum(0, -1.38, 3.64, .065, .012, diode).rotation_euler.x = pi/2
    for i in range(3):
        box(0, -.97-i*.33, .055+i*.11, 8, .34, .11, carpet)
        box(0, -.795-i*.33, .075+i*.11, 8, .01, .012, warm)
    box(0, -2.96, .165, 8, 2.03, .33, carpet)
    for x in [-2.6, -1.3, 0, 1.3, 2.6]:
        for y, z in [(-.3, 0), (-2.51, .33)]:
            prop('mid_century_lounge_chair', x, y-.06, z, 1.2, pi)
            box(x, y+1.03, z+.24, .75, .58, .32, oak, .055)
            box(x, y+1.03, z+.465, .79, .63, .22, leather, .088)
            if x < 2.6:
                drum(x+.65, y+.42, z+.3, .04, .56, gold)
                drum(x+.65, y+.42, z+.56, .224, .045, oak, .012)
                drum(x+.65, y+.42, z+.58, .228, .007, gold)
                drum(x+.65, y+.42, z+.59, .21, .015, ink, .005)
                if x != 0:
                    candles(x+.6, y+.41, z+.6)
    return (0, -.3), 0



def render():
    (x, y), yaw = theater() if room == 'theater' else villa()
    for o in scene.objects:
        o.location *= METRES
        o.scale *= METRES
        if o.type == 'LIGHT':
            o.data.energy *= METRES**2
    loc = (x*METRES, y*METRES, EYE_HEIGHT)
    cam = bpy.data.cameras.new('Seat')
    cam.type = 'PANO'
    cam.panorama_type = 'EQUIRECTANGULAR'
    scene.camera = obj(cam, loc)
    scene.camera.rotation_euler = (pi/2, 0, yaw)
    if 'save' in args:
        bpy.ops.wm.save_as_mainfile(filepath=str(CACHE / (room+'.blend')))
    if 'depth' in args:
        configure_depth()
    bpy.ops.render.render(write_still=True)


def configure_depth():
    # Inverse radial distance varies linearly with binocular disparity.
    # Raw output avoids a display transform on the numerical data.
    scene.cycles.samples = 1
    scene.cycles.use_denoising = False
    scene.cycles.max_bounces = 0
    scene.render.dither_intensity = 0
    scene.view_settings.view_transform = 'Raw'
    scene.view_settings.look = 'None'
    scene.render.image_settings.file_format = 'PNG'
    scene.render.image_settings.color_mode = 'BW'
    scene.render.image_settings.color_depth = '8'
    scene.render.filepath = str(CACHE / (output + '.png'))
    scene.view_layers[0].use_pass_z = True
    tree = bpy.data.node_groups.new('Seat depth', 'CompositorNodeTree')
    scene.compositing_node_group = tree
    tree.interface.new_socket(name='Image', in_out='OUTPUT', socket_type='NodeSocketColor')
    layers = tree.nodes.new('CompositorNodeRLayers')
    divide = tree.nodes.new('ShaderNodeMath')
    divide.operation = 'DIVIDE'
    divide.inputs[0].default_value = .32
    tree.links.new(layers.outputs['Depth'], divide.inputs[1])
    tree.links.new(divide.outputs[0], tree.nodes.new('NodeGroupOutput').inputs[0])





def sofa(x, y, count, angle=0, fabric=silk):
    # Modular outdoor and indoor seating, loose bolsters and throw pillows.
    def part(dx, dy, z, w, d, h, mat, b=.02, tilt=0, twist=0):
        o = box(x+dx*cos(angle)-dy*sin(angle), y+dy*cos(angle)+dx*sin(angle),
                z, w, d, h, mat, b, angle+twist)
        o.location.z *= 1.2
        o.scale.z *= 1.2
        o.rotation_euler.x = tilt
        return o
    part(0, 0, .12, count+.44, 1.13, .16, oak)
    part(0, -.46, .51, count+.34, .21, .7, fabric, .08)
    for i in range(count):
        dx = i + .5 - count/2
        part(dx, .07, .32, .996, .956, .27, fabric, .095)
        part(dx, -.279, .72, .997, .25, .62, fabric, .122, .18)
    for s in (-1, 1):
        part(s*(count/2+.11), 0, .42, .22, 1.06, .5, fabric, .068)
        for i, m in enumerate((green, rust if s == 1 else linen)):
            o = part(s*(count/2-.24-.26*i), .014+i*.078, .68, .48, .2, .47,
                     m, .097, .34, s*.24)
            o.rotation_euler.y = s*(.29+i*.08)
            sub = o.modifiers.new("Puff", "SUBSURF")
            sub.render_levels = 2


def books(x, y, z, angle=0):
    for i, m in enumerate([ink, white, green]):
        box(x, y, z+.017+i*.034, .25, .35, .034, m, .004, angle+.086*i)
        box(x, y, z+.017+i*.034, .252, .339, .024, linen, .002, angle+.086*i)


def inside():
    box(-.4, -.8, 4.22, 11.6, 12.5, .39, white)
    box(-.4, -.8, 4.01, 11.6, 12.5, .054, oak)
    box(-5.36, -.8, 2, .25, 12.5, 4.04, white)
    box(-.42, -6.76, 2, 10.18, .21, 4.04, oak)
    box(-.47, 5.15, 2, 10, .23, 4.04, oak)
    # Floor-to-ceiling sliders stacked at the ends of the opening.
    glass = material('Glazing', (.83, .9, 1), .05)
    glass.node_tree.nodes.get('Principled BSDF').inputs['Alpha'].default_value = .09
    for y in [-6.5, -4.6, -2.7, 2.7, 4.98]:
        box(4.63, y, 2, .13, .094, 4, ink)
    for y in [-5.55, -3.65, 3.84]:
        box(4.63, y, 2, .016, 2.25 if y > 0 else 1.9, 4, glass)
    for z in [.018, 3.94]:
        box(4.63, -.75, z, .19, 11.75, .065, ink)
    for i in range(92):
        box(-5.15+i*.105, 4.93, 2, .065, .15, 4, oak, .007)
    box(0, 4.67, 2, 5.46, .47, 4, stone, .018)
    for s in [-1, 1]:
        box(s*2.75, 4.58, 2, .026, .1, 4, warm)
        light((s*2.85, 4.62, 2), (s*3.3, 5, 2), 64, .13, length=3.9)
        light((s*2.45, 4.22, 3.88), (s*2.44, 4.49, 2.26), 36, .04, spot=1.56)
    screen(0, 4.28, 1.88, 3.1)
    box(0, 4.19, .32, 7.51, .48, .39, oak, .016)
    for i in range(8):
        box(-3.29+i*.94, 3.935, .328, .93, .054, .36, oak, .009)
    box(0, 4.18, .54, 7.56, .57, .063, stone, .009)
    box(0, 4, .635, 2.49, .159, .101, ink, .035)
    light((0, 4.04, .1), (0, 3.8, 0), 21, 7.3, length=.05)
    box(0, 3.964, .117, 7.32, .025, .014, warm)
    books(-2.78, 4.15, .575)
    candles(2.64, 4.09, .575)
    prop('ceramic_vase_03', 3.07, 4.12, .575, 1.35)
    prop('potted_plant_02', -3.98, 3.61, 0, 2.4)
    prop('potted_plant_02', 3.97, 3.92, 0, 1.73, 2)
    # Walnut library and a flush door on the left.
    box(-5.06, 1.19, 1.94, .34, 6.09, 3.9, oak)
    for i in range(5):
        box(-4.69, -1.8+i*1.5, 1.96, .48, .058, 3.94, oak)
    for j in range(5):
        z = .53+j*.704
        box(-4.68, 1.2, z, .49, 6, .057, oak, .008)
        box(-4.51, 1.2, z+.65, .03, 5.92, .015, warm)
        light((-4.53, 1.2, z+.62), (-4.78, 1.2, z), 26, .05, length=5.9)
        for i in range(4):
            y = -1.05+1.5*i
            if (i+j)%4 == 0:
                prop('potted_plant_04', -4.68, y, z+.03, 1.34)
            elif (i+j)%4 == 1:
                for k in range(7):
                    h = rand(.25, .42)
                    box(-4.68, y-.53+k*.069, z+.03+h/2, .22, .063, h,
                        random.choice([ink, linen, rust, white, green]), .004)
                books(-4.69, y+.32, z+.03)
            elif (i+j)%4 == 2:
                prop('ceramic_vase_03', -4.66, y+.23, z+.03, rand(.89, 1.38))
                drum(-4.64, y-.24, z+.137, .13, .21, gold, .02, .086)
            else:
                books(-4.69, y, z+.03, pi/2)
    box(-5.19, -3.18, 1.53, .12, 1.46, 3.06, ink)
    box(-5.11, -3.18, 1.51, .055, 1.39, 3, oak)
    drum(-5.03, -2.64, 1.22, .021, .66, gold)
    # Seating group and nested, fluted coffee tables.
    box(0, .78, .017, 6.37, 4.88, .032, wool, .013)
    for s in [-1, 1]:
        for t in [0, .034, .09]:
            box(s*(3.03-t), .78, .034, .018, 4.87, .002, linen)
    sofa(0, -.4, 3)
    sofa(-2.81, 1.25, 2, -pi/2, linen)
    for y, a in [(.61, 1.09), (2.23, 1.91)]:
        prop('modern_arm_chair_01', 2.8, y, .036, 1.2, -a)
    for x, y, r, z in [(-.45, 1.64, .803, .4), (.67, 1.39, .468, .295)]:
        drum(x, y, z/2, r*.74, z, oak, .01)
        for k in range(68):
            a = k*2*pi/68
            drum(x+r*.74*cos(a), y+r*.74*sin(a), z/2, r*.029, z, oak, n=10)
        drum(x, y, z, r, .074, stone, .019)
        drum(x, y, z-.035, r*.98, .014, gold)
    books(-.69, 1.39, .438, .22)
    prop('potted_plant_04', -.26, 1.92, .438, 1.4)
    candles(.56, 1.36, .333)
    # Dining bay, floating pendants and rear bar.
    box(0, -4.06, .78, 4.24, 1.3, .12, stone, .04)
    for x in [-1.47, 1.47]:
        drum(x, -4.06, .36, .39, .72, oak, .025, .29)
    for x in [-1.39, 0, 1.39]:
        for s in [-1, 1]:
            prop('modern_arm_chair_01', x, -4.06+s*.999, 0, .89, 0 if s > 0 else pi)
        z = 2.13+abs(x)*.21
        drum(x, -4.06, (z+4)/2, .012, 4-z, ink)
        drum(x, -4.06, z, .46, .285, gold, .02, .086)
        drum(x, -4.06, z-.14, .432, .023, warm)
        light((x, -4.06, z-.16), (x, -4.06, 0), 42, .72)
    prop('potted_plant_02', 0, -4.06, .84, .68)
    box(0, -6.28, .51, 8.2, .74, 1.02, oak)
    box(0, -6.23, 1.04, 8.31, .88, .064, stone, .012)
    for x in [-3, 0, 3]:
        box(x, -6.6, 2.35, 2.1, .085, 1.89, gold)
        box(x, -6.54, 2.35, 2.05, .06, 1.84, linen)
        for dx, h, m in [(-.34, .52, rust), (.24, .42, green), (.48, .33, oak)]:
            drum(x+dx, -6.48+dx*.021, 2.35+dx, h, .025, m).rotation_euler.x = pi/2
        downlight(x, -5.62, 3.97)
    for x in [-3.64, 3.64]:
        for y in [-3, -.52, 1.86, 3.7]:
            downlight(x, y, 3.97, 72)
    for x in [-2.84, 2.84]:
        box(x, .53, 3.958, .078, 5.81, .04, ink)
        box(x, .53, 3.932, .039, 5.76, .015, warm)
        light((x, .53, 3.91), (x, .53, 0), 89, .06, length=5.67)
    light((0, 1, 3.94), (0, 1, 0), 128, 4, (1, .78, .58))


def landscape():
    scene.world = bpy.data.worlds.new('Twilight')
    if not scene.world.node_tree:
        scene.world.use_nodes = True
    new, link = nodes(scene.world)
    env = new('ShaderNodeTexEnvironment')
    env.image = bpy.data.images.load(str(CACHE / 'sky.hdr'))
    mapping = new('ShaderNodeMapping')
    mapping.inputs['Rotation'].default_value.z = -0.72
    link(new('ShaderNodeTexCoord').outputs[0], mapping.inputs[0])
    link(mapping.outputs[0], env.inputs[0])
    sky = scene.world.node_tree.nodes['Background']
    link(env.outputs[0], sky.inputs[0])
    sky.inputs[1].default_value = .24

    # Layered ridge lines and windows winding up the far hills.
    for k in range(3):
        r = 120+k*60
        m = material('Distant hills', (.028, .04, .085), glow=.32+k*.58)
        points, faces = [], []
        for i in range(721):
            a = i*pi/360
            h = 4 + 5*k + 3*sin(a*6+2*k) + 2*cos(a*13+k) + rand(-.68, .68)
            points.extend([(r*cos(a), r*sin(a), z) for z in (-20, h)])
            if i:
                faces.append((2*i-2, 2*i-1, 2*i+1, 2*i))
            if k == 0 and i%2 == 0:
                for j in range(random.randint(0, 4)):
                    b = a + rand(0, .019)
                    box(119*cos(b), 119*sin(b), rand(-3, h-.6), .125, .125, .11,
                        random.choice([warm, diode]))
        mesh(points, faces, m)
    box(0, 0, -3.51, 240, 240, .25, green)
    window = material('Occupied', (1, .54, .23), glow=1.35)
    for i in range(22):
        a = i*.2856
        x, y = 37*cos(a), 37*sin(a)
        z = rand(-3.42, -1.2)
        for floor in range(random.randint(1, 2)):
            h = z+floor*2.94
            box(x, y, h+1.45, 7, 6, 2.9, white)
            box(x, y, h+2.86, 8.32, 7.27, .26, stone)
            for s in [-1, 1]:
                for dx in [-1.7, .6, 1.85]:
                    box(x+dx, y+3*s, h+1.4, 1.18, .08, 2.24, random.choice([ink, window]))
                    box(x+3.5*s, y+dx, h+1.4, .07, 1, 2.24, random.choice([ink, window]))
        prop('island_tree_01', x+4.31, y+3, -3.54, rand(.88, 1.67), a)


def patio():
    # Infinity edge pool with a rippled, internally illuminated surface.
    water = material('Water', (.014, .22, .34), .085, .47, .64, bump=6.8)
    new, link = nodes(water)
    bs = water.node_tree.nodes['Principled BSDF']
    noise = new('ShaderNodeTexNoise')
    noise.inputs['Scale'].default_value = 1.46
    noise.inputs['Distortion'].default_value = 2.4
    link(new('ShaderNodeTexCoord').outputs['Object'], noise.inputs[0])
    ramp = new('ShaderNodeValToRGB')
    ramp.color_ramp.elements[0].position = .29
    ramp.color_ramp.elements[0].color = (.002, .06, .11, 1)
    ramp.color_ramp.elements[1].position = .74
    ramp.color_ramp.elements[1].color = (.023, .64, .73, 1)
    link(noise.outputs[0], ramp.inputs[0])
    link(ramp.outputs[0], bs.inputs['Emission Color'])
    box(13, 0, -.062, 6, 13.05, .078, water)
    for s in [-1, 1]:
        box(13, s*6.84, -.03, 6, .68, .11, stone)
        box(13+s*3.151, 0, -.03, .302, 14.36, .11, stone)
        for y in [-5, -2.5, 0, 2.5, 5]:
            light((13+s*2.95, y, .018), (13, y, -.21), 46, .36, (.13, .87, 1))
    # Projector canvas on a low stone plinth.
    screen(17.36, 0, 2.61, 7.1, pi/2)
    if room == "living":
        box(17.33, 0, 2.61, .022, 7.1, 3.99375, linen)
    box(17.45, 0, .165, 1.61, 9.87, .33, stone, .018)
    box(16.636, 0, .24, .023, 9.68, .025, warm)
    for s in [-1, 1]:
        box(17.48, s*3.58, 2.34, .18, .14, 4.68, ink)
        box(17.36, s*3.94, .58, .32, .39, .62, ink, .021)
        for i in range(2):
            y = s*(4.97+i*2.04)
            sofa(7.6, y, 1, -pi/2)
            box(9.01, y, .178, 1.45, 1.08, .18, oak, .024)
            box(9.01, y, .315, 1.4, 1.01, .16, silk, .063)
        drum(8.27, s*6.03, .235, .32, .47, oak, .02, .22)
        drum(8.27, s*6.03, .494, .372, .066, stone, .015)
        candles(8.26, s*6.03, .53)
        box(13.12, s*9.52, .25, 11.53, 1.3, .5, white)
        box(13.12, s*9.52, .51, 11.45, 1.21, .046, green)
        for i in range(7):
            x = 8.56+i*1.41
            prop('potted_plant_04', x, 9.49*s, .52, rand(2.1, 3.5))
        for x, y in [(19, 7.3), (12.4, 10.83), (7, 10.31), (18.7, 10.78)]:
            prop('island_tree_02', x, y*s, -.31, rand(1.16, 1.59), rand(0, 6))
            light((x-.8, y*s-.6*s, .12), (x, y*s, 3.6), 520, .097, spot=1.7)
        for i in range(5):
            prop('potted_plant_02', 17.9, s*(5.52+.71*i), 0, rand(.85, 1.53), i)
        for i in range(4):
            y = s*(2.5+i*1.49)
            drum(9.51, y, .221, .075, .442, ink, .01)
            drum(9.51, y, .466, .071, .087, diode)
            drum(9.51, y, .525, .093, .03, ink)
            light((9.51, y, .42), (9.2, y, 0), 14, .2)
    sofa(7.55, 0, 3, -pi/2)
    for s in [-1, 1]:
        drum(9.43, s*1.49, .2, .33, .4, ink, .04)
        drum(9.43, s*1.49, .41, .39, .073, stone, .023)
        candles(9.41, s*1.51, .451)
    # Cantilevered second storey and balcony overlooking the terrace.
    box(-.38, -.85, 4.18, 15, 15, .31, white)
    box(5.8, -.83, 3.98, 2.56, 14.7, .13, oak)
    box(7.05, -.85, 4.14, .19, 15.02, .28, ink)
    box(7, -.85, 3.976, .027, 14.92, .03, warm)
    for y in range(-7, 7, 2):
        downlight(6.31, y, 3.906, 92)
    for y in [-6.66, 5.16]:
        box(5.02, y, 2, 2.48, .43, 4, stone)
        box(5.74, y, 5.92, 2.06, .43, 3.28, stone)
    box(.38, -.75, 5.88, 9, 12.31, 3.16, oak)
    lit = material('Upstairs glass', (.9, .52, .24), .16, .31, .64)
    glass_panel = material('Balustrade', (.32, .47, .53), .11)
    glass_panel.node_tree.nodes['Principled BSDF'].inputs['Alpha'].default_value = .33
    for i in range(9):
        y = -5.89+i*1.29
        box(4.92, y, 5.89, .067, 1.21, 3.1, lit if i%3 else ink)
        box(6.52, y, 4.83, .042, 1.28, 1.03, glass_panel)
        box(6.52, y, 5.36, .056, 1.29, .046, ink)
    box(-.3, -.75, 7.59, 14.07, 13.86, .36, white)
    for y in [-5, -2, 1, 4]:
        downlight(5.97, y, 7.398)


def villa():
    landscape()
    box(6, 0, -1.93, 27, 23.5, 3.61, white)
    for i in range(25):
        for j in range(22):
            if 17 <= i <= 22 and 4 <= j <= 17:
                continue
            box(-6.5+i, -10.5+j, -.073, .996, .996, .144, stone, .004)
    inside()
    patio()
    if room == 'living':
        return (0, -.4), 0
    return (7.55, 0), -pi/2


render()
