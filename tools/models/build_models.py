"""Enco Air5 Pro. All construction coordinates are Y-up millimetres."""
import sys
import tempfile
import subprocess
from pathlib import Path
import numpy as np
from numpy import sin, cos, pi, sqrt, clip

OUT = Path(__file__).resolve().parents[2] / "Resources/Models"
HINGE = np.array([0., 7., -11.85])
colors = dict(Shell="F4F4F2", ShellInner="EAEAE8", Groove="E4E4E2",
              Tip="E9E9E6", Metal="B5B7BA", Dark="1E1F21", LED="32E63C")
rough = dict(zip(colors, [.22, .38, .32, .60, .15, .45, .25]))


def rgb(name, case):
    h = "F3F3F1" if case and name == "Shell" else colors[name]
    return ((np.array(list(bytes.fromhex(h))) / 255 + .055) / 1.055)**2.4


def unit(v):
    return v / np.maximum(np.linalg.norm(v, axis=-1, keepdims=True), 1e-12)


def ry(a):
    a = np.deg2rad(a)
    return np.array([[cos(a), 0, sin(a)], [0, 1, 0], [-sin(a), 0, cos(a)]])


def basis(axis, up=(0, 1, 0)):
    w = unit(axis)
    u = unit(np.cross(up, w))
    return np.stack([u, np.cross(w, u), w])


def add(mat, p, f, n):
    parts.append((mat, np.asarray(p), np.asarray(f), np.asarray(n)))


def loft(mat, rings, direction, closed=False):
    """Blend unit quad normals without bias toward large adjacent faces."""
    a = np.array(rings)
    m, k, _ = a.shape
    i = np.arange(m*k).reshape(m, k)
    j = np.roll(i, -1, 1)
    q = np.stack([i, j, np.roll(j, -1, 0), np.roll(i, -1, 0)], -1)
    if not closed:
        q = q[:-1]
    p = a.reshape(-1, 3)
    q = q.reshape(-1, 4)
    v = p[q]
    normal = unit(np.cross(v[:, 2]-v[:, 0], v[:, 3]-v[:, 1]))
    if normal[0] @ direction < 0:
        normal *= -1
        q = q[:, ::-1]
    n = np.zeros_like(p)
    for col in q.T:
        np.add.at(n, col, normal)
    add(mat, p, np.vstack([q[:, [0, 1, 2]], q[:, [0, 2, 3]]]), unit(n))


def angles(k):
    return np.arange(k)*2*pi/k


def lathe(mat, center, axis, profile, aspect=1., k=64, closed=False, up=(0, 1, 0)):
    if closed:
        from scipy.interpolate import CubicSpline
        profile = np.array([*profile, profile[0]])
        distance = np.r_[0, np.cumsum(np.linalg.norm(np.diff(profile, axis=0), axis=1))]
        spline = CubicSpline(distance, profile, bc_type="periodic")
        profile = spline(np.linspace(distance[:-1], distance[1:], 3, endpoint=False).T.ravel())
    frame = basis(axis, up)
    t = angles(k)
    rings = [np.column_stack([r*cos(t), aspect*r*sin(t), np.full(k, z)]) @ frame
             + center for r, z in profile]
    r, z = np.subtract(profile[1], profile[0])
    loft(mat, rings, (z*frame[0]-r*frame[2]), closed)


def smoothmin(a, b, width):
    return np.minimum(a, b) - .25*width*np.maximum(1-abs(a-b)/width, 0)**2


def body(x, y, z):
    # Rounded box with a continuous shoulder into a diagonally tilted ellipsoid.
    a = abs(x)-1.18
    b = abs(y-14.45)-11.7
    c = abs(z-5.93)-.22
    stem = (sqrt(np.maximum(a, 0)**2 + np.maximum(b, 0)**2 + np.maximum(c, 0)**2)
            + np.minimum(np.maximum(np.maximum(a, b), c), 0)-2.75)
    h = y-22.95
    head = (sqrt((x/8.53)**2+((h+.147*x)/7.86)**2+((z-.12)/7.84)**2)-1)*8
    return smoothmin(stem, head, 1.45-.65*clip((z-6)/2, 0, 1))


def grad(p):
    return unit(np.stack([body(*(p+e).T)-body(*(p-e).T)
                          for e in np.eye(3)*.008], -1))


def project(p):
    for _ in range(4):
        p = p - body(*p.T)[..., None]*grad(p)
    return p


def inset(pos, length, width, slope=0, mat="Dark"):
    """Conform each trim ring to the moulding, burying the outer edge."""
    center = project(np.array(pos, float))
    w = grad(center)
    u, v, _ = basis(w, (slope, 1, 0))
    a = np.linspace(0, pi, 49)
    run = (length-width)*.5
    if run:
        line = np.linspace(-run, run, 17)[1:-1]
        x = np.r_[cos(a), line*0-1, -cos(a), line*0+1]
        y = np.r_[sin(a), line*0, -sin(a), line*0]
        mid = np.r_[a*0+run, line[::-1], a*0-run, line]
    else:
        x, y, mid = cos(angles(96)), sin(angles(96)), 0
    profile = [(1, -.06), (1, .009), (.98, .025), (.93, .034),
               (.80, .034), (.62, .034), (.43, .034), (.22, .034), (.001, .034)]
    rings = []
    for scale, depth in profile:
        r = width*.5*scale
        curve = center+(r*x)[:, None]*u+(mid+r*y)[:, None]*v
        # Project along a fixed axis so a circular contact stays circular
        # in its own tangent plane, even across a change in shell curvature.
        p = curve
        for _ in range(5):
            p = p-body(*p.T)[:, None]*w
        rings.append(p+w*depth)
    loft(mat, rings, u)
    from scipy.spatial import Delaunay
    p = rings[-1]
    faces = Delaunay(np.column_stack([r*x, mid+r*y])).simplices
    add(mat, p, faces, grad(p))


def grille(center, axis):
    """A flush perforated metal disc with a dark backing."""
    from scipy.spatial import Delaunay
    frame = basis(axis)
    t = angles(112)
    contours = [np.column_stack([2.16*cos(t), 2.16*sin(t)])]
    t = angles(24)
    holes = []
    for row in range(-3, 4):
        for col in range(-3, 4):
            c = np.array([col+.5*(row%2), row*sqrt(.75)])*.55
            if np.linalg.norm(c) < 1.8:
                holes.append(c)
                contours.append(c+.177*np.column_stack([cos(t), sin(t)]))
    xy = np.vstack(contours)
    f = Delaunay(xy).simplices
    mid = xy[f].mean(1)
    f = f[np.all(np.linalg.norm(mid[:, None]-holes, axis=2) > .177, axis=1)]
    p = center+np.column_stack([xy[:, 0], xy[:, 1]*1.075, xy[:, 0]*0+11.23]) @ frame
    add("Metal", p, f, np.tile(axis, (len(p), 1)))
    lathe("Dark", center, axis, [(2.19, 10.95), (2.19, 11.14), (.001, 11.14)], 1.075)


def touch_panel(border):
    """Fill the planar opening with a tangent rolled lip and a recessed pad."""
    from scipy.spatial import Delaunay
    a = np.linspace(0, pi, 65)
    line = np.linspace(16.3, 24.98, 41)[1:-1]
    nx = np.r_[cos(a), -np.ones_like(line), -cos(a), np.ones_like(line)]
    ny = np.r_[sin(a), line*0, -sin(a), line*0]
    y = np.r_[a*0+24.98, line[::-1], a*0+16.3, line]

    def ring(r, depth):
        return np.column_stack([r*nx, y+r*ny, y*0+8.9-depth])

    outer = ring(1.16, 0)
    p = np.vstack([outer, border])
    f = Delaunay(p[:, :2]).simplices
    f = f[np.any(f >= len(outer), axis=1)]
    add("Shell", p, f, np.tile([0., 0., 1.], (len(p), 1)))
    # Two quarter circles meet at a vertical tangent. Both materials share
    # positions and analytic normals along that exact contour.
    for mat, radius, sign in [("Shell", 1.16, 1), ("Groove", .80, -1)]:
        t = np.linspace(0, pi/2, 13)
        rings = [ring(radius-sign*.18*sin(b), .18-sign*.18*cos(b)) for b in t]
        normals = [np.column_stack([-nx*sin(b), -ny*sin(b), y*0+cos(b)]) for b in t]
        loft(mat, rings, [0, 0, 1])
        parts[-1][3][:] = np.vstack(normals)
    p = ring(.80, .36)
    p = np.vstack([p, [0, 20.7, 8.54]])
    i = np.arange(len(p)-1)
    add("Groove", p, np.column_stack([i, np.roll(i, -1), i*0+len(i)]),
        np.tile([0., 0., 1.], (len(p), 1)))


def stem_end(join):
    """Sweep the straight stem and its spherical corners in circular sections."""
    t = np.concatenate([np.linspace(i*pi/2, (i+1)*pi/2, 49) for i in range(4)])
    x = np.repeat([1.18, -1.18, -1.18, 1.18], 49)
    z = np.repeat([.22, .22, -.22, -.22], 49)
    def section(r, h):
        return np.column_stack([x+r*cos(t), t*0+h, 5.93+z+r*sin(t)])

    # Stitch the irregular shoulder samples to the regular cylindrical strip.
    def polar(p):
        return np.arctan2(p[:, 2]-5.93, p[:, 0]) % (2*pi)
    join = join[np.argsort(polar(join))]
    top = section(2.75, 12)
    p = np.vstack([join, top])
    i, j = len(join)-1, len(p)-1
    f = []
    for k in np.argsort(polar(p)):
        f.append([j, i, k])
        if k < len(join):
            i = k
        else:
            j = k
    add("Shell", p, np.array(f), grad(p))
    a = np.linspace(0, pi/2-.0001, 41)
    rings = [top]+[section(2.75*cos(b), 2.75*(1-sin(b))) for b in a]
    loft("Shell", rings, [1, 0, 0])
    parts[-1][3][:] = grad(parts[-1][1])
    p = np.vstack([rings[-1], [0., 0., 5.93]])
    i = np.arange(len(t))
    add("Shell", p, np.column_stack([i, np.roll(i, -1), i*0+len(i)]),
        np.tile([0., -1., 0.], (len(p), 1)))


def bud():
    from skimage.measure import marching_cubes
    parts.clear()
    # The shoulder blend tapers before reaching the flat outer face.
    # Align grid rows with the straight stem and the planar touch-panel cutout.
    steps = np.array([.236, (26.15-13)/53, .235])
    grid = np.ogrid[-38:39, 0:75, -36:41]
    field = body(grid[0]*steps[0], 13+grid[1]*steps[1], grid[2]*steps[2])
    p, f = marching_cubes(field, 0, spacing=tuple(steps), allow_degenerate=False)[:2]
    p = p.astype(float)+[-38*steps[0], 13, -36*steps[2]]
    p = np.round(p, 5)
    x, y, z = p[f].mean(1).T
    cut = (abs(x) < 1.17999) & (y > 13.49) & (y < 26.15) & (z > 8)
    idx, f = np.unique(f[~cut], return_inverse=True)
    f = f.reshape(-1, 3)
    p = project(p[idx])
    x, y, z = p.T
    panel = (abs(x) <= 1.18001) & (y >= 13.49) & (y <= 26.15001) & (z > 8.89)
    p[panel] = np.round(p[panel], 5)
    n = grad(p)
    if np.cross(p[f[0, 1]]-p[f[0, 0]], p[f[0, 2]]-p[f[0, 0]]) @ n[f[0, 0]] < 0:
        f = f[:, ::-1]
    add("Shell", p, f, n)
    touch_panel(p[panel])
    stem_end(p[p[:, 1] == 13])
    inset([7.85, 25.9, 1.9], 3.1, .94, 1.06)
    inset([-6, 27, -3.8], 2.96, .60, .75)
    inset([0, .31, 4.42], 1.36, .57)
    for side in [-1, 1]:
        inset([2.38*side, 2.15, 3.25], 2.32, 2.32, mat="Metal")
    axis = unit(np.array([.633, -.374, -.68]))
    center = np.array([0., 22.95, .12])
    lathe("Shell", center, axis, [(4.9, 5.6), (4.75, 6.48), (4.55, 6.95),
          (4.1, 7.6), (3.8, 8.25), (3.8, 11), (.001, 11)], .95)
    lathe("Tip", center, axis, [(6.05, 7.42), (6.18, 7.49), (6.22, 7.65),
          (6.2, 8.27), (6.09, 9), (5.89, 9.75), (5.57, 10.46), (5.12, 11.16),
          (4.54, 11.78), (3.95, 12.22), (3.4, 12.49), (2.91, 12.64),
          (2.57, 12.67), (2.34, 12.6), (2.18, 12.46), (2.12, 12.23),
          (2.1, 11.06), (2.3, 10.71), (3.47, 10.52), (3.55, 9.32),
          (3.79, 8.9), (4.45, 8.9), (5.23, 8.45), (5.69, 7.55), (5.85, 7.43)],
          1.075, 144, True)
    grille(center, axis)
    return parts.copy()


parts = []

def sp(x, power):
    return np.sign(x)*abs(x)**power


def radii(y):
    return np.array([31.685*sqrt(max(0, 1-(y/25.015)**2)),
                     12.37*max(0, 1-abs(y/25.015)**2.65)**(1/2.65)])


def ring(x, y, z, power=.655, k=224):
    # Uniform polar angles avoid wide facets at the superellipse axes.
    a = angles(k)
    t = np.arctan2(sp(sin(a), 1/power), sp(cos(a), 1/power))
    return np.column_stack([x*sp(cos(t), power), np.full(k, y), z*sp(sin(t), power)])


def casing(lid):
    parts.clear()
    sign = 1 if lid else -1
    y0 = 7+sign*.11
    def edge(offset, inset):
        y = y0+sign*offset
        x, z = radii(y)
        return ring(x-inset, y, z-inset)
    shell = [edge(*a) for a in [(0, 1.05), (0, .53), (.04, .32), (.13, .16),
                                 (.26, .055), (.43, .009), (.61, 0)]]
    for a in np.linspace(np.arcsin((sign*y0+.8)/25.015), pi/2 if lid else 1.34, 61):
        y = sign*25.015*sin(a)
        x, z = radii(y)
        shell.append(ring(max(x, .005), y, max(z, .005)))
    exterior_end = len(shell)
    if not lid:
        shell.extend([ring(*a) for a in [(6.3, -24.51, 3.97), (5.56, -24.61, 3.04),
            (5.03, -24.68, 2.25, .56), (4.78, -24.7, 1.91, .55),
            (4.63, -24.68, 1.76, .55), (4.53, -24.58, 1.66, .55),
            (4.5, -24.43, 1.63, .55)]])
        loft("Dark", [shell[-1], ring(4.5, -22.5, 1.63, .55),
                      ring(.001, -22.5, .001)], [-1, 0, 0])
        loft("Metal", [ring(*a, .5, 48) for a in [(3.2, -22.6, .4), (3.2, -24, .4),
             (3.1, -24.1, .32), (.001, -24.1, .001)]], [1, 0, 0])
        y = -14.8
        slope = (radii(y+.001)[1]-radii(y-.001)[1])/.002
        lathe("Groove", [0, y, radii(y)[1]], [0, -slope, 1],
              [(.65, -.22), (.65, .015), (.58, .07), (.001, .07)], k=80)
        lathe("LED", [0, y, radii(y)[1]], [0, -slope, 1],
              [(.49, .06), (.47, .11), (.001, .116)], k=80)
    loft("Shell", shell, [0, -sign, 0])
    # Differentiate the superellipse on the broad exterior, including the crown.
    points, normals = parts[-1][1::2]
    skin = points.reshape(len(shell), -1, 3)[6:exterior_end]
    x, y, z = skin.transpose(2, 0, 1)
    h = y/25.015
    rx = 31.685*sqrt(np.maximum(1-h*h, 1e-12))
    rz = 12.37*np.maximum(1-abs(h)**2.65, 1e-12)**(1/2.65)
    dx, dz = sp(x/rx, 2/.655-1)/rx, sp(z/rz, 2/.655-1)/rz
    dy = (dx*x*h/np.maximum(1-h*h, 1e-12)
          + dz*z*sp(h, 1.65)/np.maximum(1-abs(h)**2.65, 1e-12))/25.015
    normals.reshape(len(shell), -1, 3)[6:exterior_end] = unit(np.stack([dx, dy, dz], -1))
    rim = [edge(*a) for a in [(0, 1.05), (0, 1.2), (-.018, 1.31),
           (-.045, 1.4), (-.06, 1.53), (-.06, 1.71)]]
    loft("ShellInner", rim, [0, -sign, 0])
    # Two matching halves share the deck centreline.
    outer = np.roll(rim[-1], 56, 0)[:113]
    border = np.vstack([outer, np.linspace(outer[-1], outer[0], 49)[1:-1]])
    h = border[0, 1]
    t = np.arctan2(sp(border[:, 2]/9.83, 1/.76), sp((border[:, 0]-13.55)/13.28, 1/.76))
    def well(x, depth, z, cx=13.55, cz=0, power=.76):
        return np.column_stack([cx+x*sp(cos(t), power), np.full_like(t, h+sign*depth),
                                cz+z*sp(sin(t), power)*(1-.012*cos(t))])
    rings = [border, well(13.21, 0, 9.66), well(13.05, .036, 9.56),
             well(12.9, .13, 9.46), well(12.78, .31, 9.39)]
    if lid:
        for a in np.linspace(.05, pi/2-.0001, 37):
            rings.append(well(12.75*cos(a), .34+10.98*sin(a), 9.35*cos(a),
                              13.55+.52*sin(a)**2))
    else:
        rings.extend(well(*a) for a in [(12.72, .6, 9.34), (12.64, 2, 9.28),
            (12.55, 4, 9.12), (12.35, 6, 8.92), (12.01, 7.6, 8.53),
            (10.8, 9.25, 8.02), (9.9, 10.5, 7.48, 13.55, .53), (9, 11.55, 6.98, 14, .91),
            (7.9, 12.21, 6.45, 14.9, 1.46), (6.6, 12.65, 5.95, 16, 1.85),
            (5.25, 12.97, 5.48, 17.25, 2.13), (4.26, 13.38, 5.1, 18.6, 2.74),
            (3.99, 13.88, 4.94, 18.95, 2.82, .84), (3.98, 14.6, 4.92, 18.95, 2.82, .82),
            (3.98, 21, 4.92, 18.95, 2.82, .82), (3.83, 22, 4.74, 18.95, 2.82),
            (3.22, 22.9, 4.16, 18.95, 2.82), (2, 23.57, 2.9, 18.95, 2.82),
            (.001, 23.88, .001, 18.95, 2.82)])
    for s in [1, -1]:
        loft("ShellInner", [r*[s, 1, 1] for r in rings], [0, -sign, 0])
    if not lid:
        for _, p, _, n in parts:
            below = p[:, 1] < 0
            p[below, 1] *= 25.015/24.7
            n[below, 1] *= 24.7/25.015
            n[:] = unit(n)
    return parts.copy()


def transformed(mesh, matrix=np.eye(3), shift=0):
    return [(m, p@matrix.T+shift, f if np.linalg.det(matrix)>0 else f[:, ::-1],
             unit(n@np.linalg.inv(matrix))) for m, p, f, n in mesh]


def build():
    raw = bud()
    pts = np.vstack([p for _, p, _, _ in raw])
    scale = np.diag([19.58, 30.91, 19.93]/np.ptp(pts, axis=0))
    raw = transformed(raw, scale)
    # Keep the original volume centroid and seat datum fixed across mesh changes.
    center = np.array([.88616123, 19.90783863, .50778282])
    left = transformed(raw, shift=-center)
    right = transformed(left, np.diag([-1, 1, 1]))
    seat = np.array([-13.92727, 5.50731, .72008])
    print("centroid", center, "seat left", seat)
    return left, right, casing(False), casing(True), seat


def render(data, folder):
    import bpy
    from mathutils import Vector, Matrix
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.render.engine = 'CYCLES'
    sc.cycles.samples = 16
    sc.cycles.use_denoising = True
    sc.cycles.max_bounces = 4
    sc.render.resolution_x = sc.render.resolution_y = 384
    sc.render.resolution_percentage = 100
    sc.render.film_transparent = True
    sc.view_settings.exposure = .16
    sc.view_settings.view_transform = 'AgX'
    sc.view_settings.look = 'AgX - Medium High Contrast'
    sc.world = bpy.data.worlds.new('Studio')
    sc.world.use_nodes = True
    sc.world.node_tree.nodes.get("Background").inputs[0].default_value = (.51, .5, .49, 1)

    def link(data):
        obj = bpy.data.objects.new(data.name, data)
        sc.collection.objects.link(obj)
        return obj

    for location, energy, width, height in [((-44, 70, 55), 160000, 58, 85),
            ((52, 16, 26), 55000, 15, 76), ((10, 50, -50), 115000, 60, 18), ((-16, -14, -55), 65000, 65, 40),
            ((-30, -40, 20), 24000, 35, 55)]:
        light = link(bpy.data.lights.new('Box', 'AREA'))
        light.data.energy = energy
        light.data.shape = 'RECTANGLE'
        light.data.size = width
        light.data.size_y = height
        light.location = location
        light.rotation_euler = Vector(location).to_track_quat('Z', 'Y').to_euler()
    camera = sc.camera = link(bpy.data.cameras.new('View'))
    camera.data.type = 'ORTHO'
    left, right, base, lid, seat = data
    a = np.deg2rad(-105)
    rot = np.array([[1, 0, 0], [0, cos(a), -sin(a)], [0, sin(a), cos(a)]])
    opened = base+transformed(lid, rot, HINGE-rot@HINGE)
    seated = transformed(left, ry(-59), seat)+transformed(right, ry(59), seat*[-1, 1, 1])
    def shot(name, meshes, span, target, view):
        camera.data.ortho_scale = span
        camera.location = np.array(target)+unit(view)*200
        camera.rotation_euler = Matrix(basis(view).T.tolist()).to_euler()
        if name == "08":
            camera.rotation_euler = (Matrix(basis(view).T.tolist()) @ Matrix.Rotation(.92, 3, "Z")).to_euler()
        objects = []
        for m, p, f, n in meshes:
            geo = bpy.data.meshes.new(m)
            geo.from_pydata(p.tolist(), [], f.tolist())
            geo.update()
            geo.polygons.foreach_set('use_smooth', np.ones(len(f), bool))
            geo.normals_split_custom_set_from_vertices(n.tolist())
            obj = link(geo)
            objects.append(obj)
            mat = bpy.data.materials.new(m)
            mat.use_nodes = True
            inputs = mat.node_tree.nodes.get('Principled BSDF').inputs
            inputs['Base Color'].default_value = (*rgb(m, span>50), 1)
            inputs['Roughness'].default_value = rough[m]
            inputs['Metallic'].default_value = float(m == 'Metal')
            inputs['Coat Weight'].default_value = .22 if m == 'Shell' else 0
            geo.materials.append(mat)
        sc.render.filepath = str(folder/(name+'.png'))
        bpy.ops.render.render(write_still=True)
        for obj in objects:
            bpy.data.objects.remove(obj, do_unlink=True)
    shot('06', left, 36, [1, -4.5, 0], [0, 0, 1])
    shot('07', left, 36, [1, -4.5, 0], [0, 0, -1])
    a = np.deg2rad(-30)
    roll = np.array([[cos(a), -sin(a), 0], [sin(a), cos(a), 0], [0, 0, 1]])
    shot('11', transformed(right, roll@ry(6)), 38, [-2, -4, 0], [0, 0, -1])
    shot('08', base+lid, 75, [0, 0, 0], [.55, -.58, 1])
    shot('04', opened+seated, 73, [0, 2, 0], [0, .165, 1])
    shot('10', opened+transformed(right, ry(59), seat*[-1, 1, 1])+
         transformed(right, ry(-14), [-12, 40, 1]), 90, [0, 13, 0], [-.49, .22, 1])


def package(name, groups, folder):
    from pxr import Usd, UsdGeom, UsdShade, UsdUtils, Sdf, Vt, Gf
    path = folder/(name+'.usdc')
    stage = Usd.Stage.CreateNew(str(path))
    UsdGeom.SetStageUpAxis(stage, UsdGeom.Tokens.y)
    UsdGeom.SetStageMetersPerUnit(stage, 1.)
    root = '/'+name
    stage.SetDefaultPrim(UsdGeom.Xform.Define(stage, root).GetPrim())
    mats = {}
    UsdGeom.Scope.Define(stage, root+'/Looks')
    for label, pieces in groups.items():
        parent = root+'/'+label if label else root
        offset = HINGE if label == 'Lid' else np.zeros(3)
        if label:
            xf = UsdGeom.Xform.Define(stage, parent)
            if offset.any():
                xf.AddTranslateOp().Set(Gf.Vec3d(*(offset*.001)))
        for material in sorted(set(p[0] for p in pieces)):
            if material not in mats:
                base = root+'/Looks/'+material
                mat = UsdShade.Material.Define(stage, base)
                shader = UsdShade.Shader.Define(stage, base+'/Surface')
                shader.CreateIdAttr('UsdPreviewSurface')
                color = Gf.Vec3f(*map(float, rgb(material, name == 'Case')))
                shader.CreateInput('diffuseColor', Sdf.ValueTypeNames.Color3f).Set(color)
                for attr, value in dict(roughness=rough[material], metallic=float(material=='Metal'),
                                        clearcoat=.22 if material=='Shell' else 0.,
                                        clearcoatRoughness=.16).items():
                    shader.CreateInput(attr, Sdf.ValueTypeNames.Float).Set(value)
                mat.CreateSurfaceOutput().ConnectToSource(shader.ConnectableAPI(), 'surface')
                mats[material] = mat
            verts, norms, indices = [], [], []
            count = 0
            for m, p, f, n in pieces:
                if m == material:
                    verts.append((p-offset)*.001)
                    norms.append(n)
                    indices.append(f+count)
                    count += len(p)
            mesh = UsdGeom.Mesh.Define(stage, parent+'/'+material+'Mesh')
            points = Vt.Vec3fArray.FromNumpy(np.vstack(verts).astype('f'))
            faces = np.vstack(indices).astype('i')
            mesh.CreateSubdivisionSchemeAttr('none')
            mesh.CreatePointsAttr(points)
            mesh.CreateExtentAttr(UsdGeom.PointBased.ComputeExtent(points))
            mesh.CreateFaceVertexCountsAttr(Vt.IntArray.FromNumpy(np.full(len(faces), 3, 'i')))
            mesh.CreateFaceVertexIndicesAttr(Vt.IntArray.FromNumpy(faces.flatten()))
            mesh.CreateNormalsAttr(Vt.Vec3fArray.FromNumpy(np.vstack(norms).astype('f')))
            mesh.SetNormalsInterpolation('vertex')
            UsdShade.MaterialBindingAPI.Apply(mesh.GetPrim()).Bind(mats[material])
    stage.GetRootLayer().Save()
    dest = str(OUT/(name+'.usdz'))
    if not UsdUtils.CreateNewUsdzPackage(Sdf.AssetPath(str(path)), dest):
        raise RuntimeError(dest)
    check = Usd.Stage.Open(dest)
    bounds = UsdGeom.BBoxCache(Usd.TimeCode.Default(), ['default']).ComputeWorldBound(
        check.GetDefaultPrim()).ComputeAlignedRange()
    total = sum(len(UsdGeom.Mesh(p).GetFaceVertexCountsAttr().Get()) for p in check.Traverse()
                if p.IsA(UsdGeom.Mesh))
    print(name, total, bounds, sorted(p.GetName() for p in check.Traverse() if p.IsA(UsdShade.Material)))
    assert total <= 150000 and Path(dest).stat().st_size <= 4_000_000
    subprocess.run(['xcrun', 'usdchecker', '--arkit', dest], check=True)


if __name__ == '__main__':
    OUT.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        left, right, base, lid, seat = build()
        package('BudLeft', {'': left}, folder)
        package('BudRight', {'': right}, folder)
        package('Case', {'Base': base, 'Lid': lid}, folder)
        if len(sys.argv) > 1:
            render((left, right, base, lid, seat), Path(sys.argv[1]).resolve())

