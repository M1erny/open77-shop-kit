"""Builds a shop level in Unreal Engine from a level file (shop_level.py): the GLB modules, the goods on the
shelves (one model per product, one actor per pack of the pick map), the lights, a sky and a visitor's start.

Run inside the editor by shop.sh build. Modules and goods already imported are used as they are
(shop.sh build --fresh imports them again); the level itself is always made anew.
"""
import os
import sys

import unreal

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)
import shop_level  # noqa: E402
import shop_run  # noqa: E402
from shop_run import log  # noqa: E402

LEVEL = shop_level.Level(os.environ["SHOP_LEVEL"])
PATCHED = os.path.join(shop_run.OUT, "glb")
CONTENT = "/Game/Shop/" + LEVEL.name
MAP = CONTENT + "/Map"

ACTORS = unreal.get_editor_subsystem(unreal.EditorActorSubsystem)
LEVELS = unreal.get_editor_subsystem(unreal.LevelEditorSubsystem)
MESHES = unreal.get_editor_subsystem(unreal.StaticMeshEditorSubsystem)


def meshes_under(path):
    out = []
    for asset in unreal.EditorAssetLibrary.list_assets(path, recursive=True, include_folder=False):
        obj = unreal.EditorAssetLibrary.load_asset(asset)
        if isinstance(obj, unreal.StaticMesh):
            out.append(obj)
    return out


def no_nanite(meshes):
    """The meshes as modelled. The importer makes every mesh a Nanite one, and Nanite cannot carry glass or
    decals: the engine then draws a simplified stand-in. A shop of a few million triangles needs none of it."""
    for mesh in meshes:
        settings = MESHES.get_nanite_settings(mesh)
        if settings.get_editor_property("enabled"):
            settings.set_editor_property("enabled", False)
            MESHES.set_nanite_settings(mesh, settings, True)


def import_glb(file, dest):
    """Import one GLB with Interchange into `dest` (once), answer its static meshes."""
    if unreal.EditorAssetLibrary.does_directory_exist(dest):
        found = meshes_under(dest)
        if found:
            return found, False
    source = unreal.InterchangeManager.create_source_data(file)
    params = unreal.ImportAssetParameters()
    params.set_editor_property("is_automated", True)
    params.set_editor_property("replace_existing", True)
    unreal.InterchangeManager.get_interchange_manager_scripted().import_asset(dest, source, params)
    found = meshes_under(dest)
    if not found:
        raise RuntimeError("nothing came out of %s" % file)
    no_nanite(found)
    unreal.EditorAssetLibrary.save_directory(dest, only_if_is_dirty=True, recursive=True)
    return found, True


def solid(meshes):
    """A visitor is stopped by each triangle of a solid module (its own mesh is its collision)."""
    for mesh in meshes:
        body = mesh.get_editor_property("body_setup")
        if body is not None:
            body.set_editor_property("collision_trace_flag", unreal.CollisionTraceFlag.CTF_USE_COMPLEX_AS_SIMPLE)
            mesh.modify()


def no_collision(comp):
    comp.set_collision_enabled(unreal.CollisionEnabled.NO_COLLISION)
    comp.set_collision_profile_name("NoCollision")


def spawn(mesh, location, yaw, folder, label, collide):
    actor = ACTORS.spawn_actor_from_object(mesh, unreal.Vector(*location), unreal.Rotator(0.0, 0.0, yaw))
    actor.set_actor_label(label)
    actor.set_folder_path(folder)
    comp = actor.static_mesh_component
    comp.set_mobility(unreal.ComponentMobility.STATIC)
    if not collide:
        # The importer gives every mesh a box or hull of its own: a closed sliding door then shuts the doorway.
        no_collision(comp)
    # Signs and light panels light what is around them: tell the engine they are lamps.
    if any(m and ("Emit" in m.get_name() or "Neon" in m.get_name() or "Light" in m.get_name()) for m in comp.get_materials()):
        try:
            comp.set_editor_property("emissive_light_source", True)
        except Exception:  # noqa: BLE001  (an engine without the switch draws them as before)
            pass
    return actor


def check_size(mesh, dims, model_id):
    """A goods model must come in at its manifest size, W along X, D along Y, H along Z (cm): this catches a
    change in the importer's units or axes before a whole shop is placed wrong."""
    box = mesh.get_bounding_box()
    got = (box.max.x - box.min.x, box.max.y - box.min.y, box.max.z - box.min.z)
    want = tuple(v * 100.0 for v in dims)
    off = max(abs(g - w) / w for g, w in zip(got, want))
    log("size: %s is %.1f x %.1f x %.1f cm, the manifest says %.1f x %.1f x %.1f" % ((model_id,) + got + want))
    if off > 0.05:
        raise RuntimeError("%s came in %.0f%% off its manifest size: the importer's axes or units are not the ones shop_level.py assumes" % (model_id, off * 100))


def add_lights():
    count = 0
    for light in LEVEL.lights():
        at = unreal.Vector(*light["location"])
        forward = unreal.Vector(*light["forward"])
        if light["type"] == "area":
            actor = ACTORS.spawn_actor_from_class(unreal.RectLight, at, unreal.MathLibrary.make_rot_from_xy(forward, unreal.Vector(*light["right"])))
            comp = actor.get_component_by_class(unreal.RectLightComponent)
            comp.set_editor_property("source_width", light["size"][0])
            comp.set_editor_property("source_height", light["size"][1] if len(light["size"]) > 1 else light["size"][0])
        elif light["type"] == "spot":
            actor = ACTORS.spawn_actor_from_class(unreal.SpotLight, at, unreal.MathLibrary.make_rot_from_x(forward))
            comp = actor.get_component_by_class(unreal.SpotLightComponent)
            comp.set_editor_property("outer_cone_angle", light["cone_deg"] / 2.0)
            comp.set_editor_property("inner_cone_angle", light["cone_deg"] / 2.0 * 0.65)
        else:
            actor = ACTORS.spawn_actor_from_class(unreal.PointLight, at, unreal.Rotator(0.0, 0.0, 0.0))
            comp = actor.get_component_by_class(unreal.PointLightComponent)
            comp.set_editor_property("source_radius", light["radius"])
        comp.set_mobility(unreal.ComponentMobility.MOVABLE)
        comp.set_editor_property("intensity_units", unreal.LightUnits.CANDELAS)
        comp.set_editor_property("intensity", light["intensity"])
        comp.set_light_color(unreal.LinearColor(light["color"][0], light["color"][1], light["color"][2], 1.0), True)
        comp.set_editor_property("attenuation_radius", 1200.0)
        actor.set_actor_label(light["name"])
        actor.set_folder_path("Shop/Lights")
        count += 1
    log("lights: %d" % count)


def add_environment():
    volume = ACTORS.spawn_actor_from_class(unreal.PostProcessVolume, unreal.Vector(0.0, 0.0, 0.0), unreal.Rotator(0.0, 0.0, 0.0))
    volume.set_actor_label("Shop_Look")
    volume.set_folder_path("Shop/Look")
    volume.set_editor_property("unbound", True)
    s = volume.get_editor_property("settings")
    # Manual exposure: the lights are in Blender's units, where exposure 0 looks like Blender's own render.
    for name, value in (("auto_exposure_method", unreal.AutoExposureMethod.AEM_MANUAL), ("auto_exposure_apply_physical_camera_exposure", False),
                        ("auto_exposure_bias", LEVEL.exposure()), ("bloom_intensity", 1.0), ("lumen_final_gather_quality", 2.0)):
        s.set_editor_property("override_" + name, True)
        s.set_editor_property(name, value)
    volume.set_editor_property("settings", s)
    ACTORS.spawn_actor_from_class(unreal.SkyAtmosphere, unreal.Vector(0.0, 0.0, 0.0), unreal.Rotator(0.0, 0.0, 0.0)).set_folder_path("Shop/Look")
    sun = ACTORS.spawn_actor_from_class(unreal.DirectionalLight, unreal.Vector(0.0, 0.0, 1500.0), unreal.Rotator(0.0, -38.0, 115.0))
    sun.set_actor_label("Shop_Sky_Light_Source")
    sun.set_folder_path("Shop/Look")
    comp = sun.get_component_by_class(unreal.DirectionalLightComponent)
    comp.set_mobility(unreal.ComponentMobility.MOVABLE)
    comp.set_editor_property("intensity", 0.5)              # a dim night sky; the shop's own lamps do the work
    comp.set_light_color(unreal.LinearColor(0.55, 0.68, 1.0, 1.0), True)
    comp.set_editor_property("atmosphere_sun_light", True)
    sky = ACTORS.spawn_actor_from_class(unreal.SkyLight, unreal.Vector(0.0, 0.0, 1000.0), unreal.Rotator(0.0, 0.0, 0.0))
    sky.set_folder_path("Shop/Look")
    comp = sky.get_component_by_class(unreal.SkyLightComponent)
    comp.set_mobility(unreal.ComponentMobility.MOVABLE)
    comp.set_editor_property("real_time_capture", True)
    comp.set_editor_property("intensity", 4.0)


def add_start():
    s = LEVEL.start()
    start = ACTORS.spawn_actor_from_class(unreal.PlayerStart, unreal.Vector(*s["location"]), unreal.Rotator(0.0, 0.0, s["yaw"]))
    start.set_actor_label("Shop_Start")
    start.set_folder_path("Shop/Look")
    log("start: %s, yaw %.0f" % (s["location"], s["yaw"]))


def steps():
    yield 10
    modules = LEVEL.modules(patched_dir=PATCHED)
    imported = {}
    for module in modules:
        found, new = import_glb(module["file"], "%s/Modules/%s" % (CONTENT, module["name"]))
        if module["solid"]:
            solid(found)
        imported[module["name"]] = found
        log("%s: %d meshes%s, %d triangles" % (module["name"], len(found), " imported" if new else "", sum(m.get_num_triangles(0) for m in found)))
        yield 2
    models, placements, warnings = LEVEL.goods()
    for w in warnings:
        log("warning: " + w)
    goods = {}
    for i, model in enumerate(models):
        found, _ = import_glb(model["file"], "%s/Goods/%s" % (CONTENT, model["id"]))
        goods[model["id"]] = found[0]
        if i == 0:
            check_size(found[0], model["dims"], model["id"])
        if i % 8 == 7:
            yield 1
    if not LEVELS.new_level(MAP):
        raise RuntimeError("could not make the level %s" % MAP)
    yield 5
    for module in modules:
        pivot = shop_level.ue_point(module["pivot"])
        for mesh in imported[module["name"]]:
            spawn(mesh, pivot, 0.0, "Shop/" + module["name"], mesh.get_name(), module["solid"])
    for n, p in enumerate(placements):
        # Goods never collide: hundreds of packs are not worth a collision shape, and a visitor reaches past them.
        spawn(goods[p["model"]], p["location"], p["yaw"], "Shop/Goods/" + p["model"], "%s_%03d" % (p["model"], n), False)
    log("goods: %d packs of %d models" % (len(placements), len(models)))
    add_lights()
    add_environment()
    add_start()
    yield 5
    LEVELS.save_current_level()
    unreal.EditorAssetLibrary.save_directory(CONTENT, only_if_is_dirty=True, recursive=True)
    log("level saved: %s, %d actors" % (MAP, len(ACTORS.get_all_level_actors())))
    yield 5


shop_run.run(steps, "build")
