"""Makes levels from the engine's basic shapes: Example, and Template and Zombies for new projects.

It also shows how to build a map with a script. Run it with the name of the level:
  UnrealEditor-Cmd Development.uproject -run=pythonscript -script="/full/path/to/Tools/make_levels.py Example"
The templates are made by make_template.sh.
"""
import sys

import unreal

levels = unreal.get_editor_subsystem(unreal.LevelEditorSubsystem)
actors = unreal.get_editor_subsystem(unreal.EditorActorSubsystem)
assets = unreal.EditorAssetLibrary
materials = unreal.MaterialEditingLibrary


def material(name, colour, roughness):
    path = f"{materials_in}/{name}"
    if assets.does_asset_exist(path):
        return unreal.load_asset(path)
    made = unreal.AssetToolsHelpers.get_asset_tools().create_asset(name, materials_in, unreal.Material, unreal.MaterialFactoryNew())
    base = materials.create_material_expression(made, unreal.MaterialExpressionConstant3Vector, -300, 0)
    base.constant = unreal.LinearColor(*colour, 1)
    materials.connect_material_property(base, "", unreal.MaterialProperty.MP_BASE_COLOR)
    rough = materials.create_material_expression(made, unreal.MaterialExpressionConstant, -300, 200)
    rough.r = roughness
    materials.connect_material_property(rough, "", unreal.MaterialProperty.MP_ROUGHNESS)
    materials.recompile_material(made)
    assets.save_asset(path)
    return made


def add(kind, name, place, rotation=(0, 0, 0)):
    pitch, yaw, roll = rotation
    actor = actors.spawn_actor_from_class(kind, unreal.Vector(*place), unreal.Rotator(roll=roll, pitch=pitch, yaw=yaw))
    actor.set_actor_label(name)
    return actor


def shape(name, place, size, look, mesh="Cube", rotation=(0, 0, 0)):
    """`place` is the middle and `size` the full size, in centimetres."""
    actor = add(unreal.StaticMeshActor, name, place, rotation)
    actor.static_mesh_component.set_static_mesh(unreal.load_asset(f"/Engine/BasicShapes/{mesh}"))
    actor.static_mesh_component.set_material(0, look)
    actor.set_actor_scale3d(unreal.Vector(*(side / 100 for side in size)))
    return actor


def box(kind, name, place, half):
    actor = add(kind, name, place)
    actor.set_editor_property("extent", unreal.Vector(*half))
    return actor


def light(kind, name, place, rotation, intensity):
    actor = add(kind, name, place, rotation)
    component = actor.get_component_by_class(unreal.LightComponentBase)
    component.set_editor_property("mobility", unreal.ComponentMobility.MOVABLE)
    component.set_editor_property("intensity", intensity)
    return component


def gate_with_button(place, colour, panel, opens=True):
    """A gate in a wall along X, until a player uses the button beside it.

    Without `opens`, the Level Blueprint opens it.
    """
    x, y = place
    gate = shape("east", (x, y, 150), (300, 20, 300), colour)
    gate.set_editor_property("tags", ["Gate"])
    shape("Panel", (x - 210, y + 15, 120), (20, 10, 30), panel)
    button = add(unreal.BDSMButton, "open_east", (x - 210, y + 30, 120))
    button.set_editor_property("text", "OPEN THE GATE")
    if opens:
        button.set_editor_property("opens_gate", "east")


def example():
    # A yard of 40 by 40 metres. A wall with two openings hides the zombie spawns from the start.
    shape("Floor", (0, 0, -50), (4000, 4000, 100), concrete)
    for name, place, size in (("Wall_North", (0, 1990, 200), (4000, 20, 400)), ("Wall_South", (0, -1990, 200), (4000, 20, 400)),
                              ("Wall_East", (1990, 0, 200), (20, 4000, 400)), ("Wall_West", (-1990, 0, 200), (20, 4000, 400)),
                              ("Middle_West", (-1500, 0, 200), (1000, 20, 400)), ("Middle", (0, 0, 200), (1400, 20, 400)),
                              ("Middle_East", (1500, 0, 200), (1000, 20, 400))):
        shape(name, place, size, plaster)
    shape("Ramp", (-1000, 1000, 95), (600, 300, 20), wood, rotation=(20, 0, 0))
    shape("Platform", (-1575, 1000, 100), (610, 300, 200), wood)
    shape("NOCOL_Lamp", (0, 1000, 390), (60, 60, 20), wood, "Cylinder")

    add(unreal.BDSMPlayerStart, "Start_1", (-100, 1600, 0), (0, -90, 0))
    add(unreal.BDSMPlayerStart, "Start_2", (100, 1600, 0), (0, -90, 0))
    box(unreal.BDSMZombieZone, "yard", (0, 0, 200), (1980, 1980, 250))
    for number, place in enumerate(((-1700, -1700, 0), (0, -1000, 0), (1700, -1700, 0)), 1):
        add(unreal.BDSMZombieSpawn, f"Spawn_{number}", place)
    trigger = box(unreal.BDSMTrigger, "crossed", (0, -400, 150), (1900, 300, 150))
    trigger.set_editor_property("once", False)
    # A gate closes the eastern opening.
    gate_with_button((850, 0), wood, concrete)
    add(unreal.BDSMWeaponBox, "Weapons", (1500, 1850, 0))
    add(unreal.BDSMMarker, "platform", (-1600, 1000, 200))

    light(unreal.PointLight, "Lamp", (0, 1000, 350), (0, 0, 0), 30).set_editor_property("light_color", unreal.Color(r=255, g=200, b=150))


def template():
    # A yard of 24 by 24 metres. The zombies start behind the wall, and come through the opening.
    shape("Floor", (0, 0, -50), (2400, 2400, 100), concrete)
    for name, place, size in (("Wall_North", (0, 1190, 200), (2400, 20, 400)), ("Wall_South", (0, -1190, 200), (2400, 20, 400)),
                              ("Wall_East", (1190, 0, 200), (20, 2400, 400)), ("Wall_West", (-1190, 0, 200), (20, 2400, 400)),
                              ("Middle_West", (-1050, 0, 200), (300, 20, 400)), ("Middle", (0, 0, 200), (1200, 20, 400)),
                              ("Middle_East", (1050, 0, 200), (300, 20, 400))):
        shape(name, place, size, plaster)
    add(unreal.BDSMPlayerStart, "Start_1", (-100, 900, 0), (0, -90, 0))
    add(unreal.BDSMPlayerStart, "Start_2", (100, 900, 0), (0, -90, 0))
    box(unreal.BDSMZombieZone, "yard", (0, 0, 200), (1180, 1180, 250))
    add(unreal.BDSMZombieSpawn, "Spawn_1", (-300, -1000, 0))
    add(unreal.BDSMZombieSpawn, "Spawn_2", (300, -1000, 0))
    gate_with_button((750, 0), wood, concrete, opens=False)


def zombies():
    # Two rooms of 20 by 20 metres. In each, the zombies start behind walls in the corners. A door slides into the wall between them.
    shape("Floor", (0, 0, -50), (2040, 4040, 100), concrete)
    shape("Ceiling", (0, 0, 410), (2040, 4040, 20), concrete)
    for name, place, size in (("Wall_North", (0, 2010, 200), (2040, 20, 400)), ("Wall_South", (0, -2010, 200), (2040, 20, 400)),
                              ("Wall_East", (1010, 0, 200), (20, 4000, 400)), ("Wall_West", (-1010, 0, 200), (20, 4000, 400)),
                              ("Middle_West", (-575, 0, 200), (850, 20, 400)), ("Middle_East", (575, 0, 200), (850, 20, 400)),
                              ("Middle_Top", (0, 0, 350), (300, 20, 100)),
                              ("Hall_Corner_West", (-775, 1500, 200), (450, 20, 400)), ("Hall_Corner_East", (775, 1500, 200), (450, 20, 400)),
                              ("Storage_Corner_West", (-775, -1500, 200), (450, 20, 400)), ("Storage_Corner_East", (775, -1500, 200), (450, 20, 400))):
        shape(name, place, size, plaster)
    # Thinner than the wall, so that it disappears in it.
    shape("storage_door", (0, 0, 150), (300, 12, 300), wood)
    shape("Panel", (-210, 15, 120), (20, 10, 30), concrete)
    button = add(unreal.BDSMButton, "open_storage", (-210, 30, 120))
    button.set_editor_property("text", "OPEN THE STORAGE ROOM")

    add(unreal.BDSMPlayerStart, "Start_1", (-100, 400, 0), (0, 90, 0))
    add(unreal.BDSMPlayerStart, "Start_2", (100, 400, 0), (0, 90, 0))
    box(unreal.BDSMZombieZone, "hall", (0, 1000, 200), (980, 980, 220))
    box(unreal.BDSMZombieZone, "storage", (0, -1000, 200), (980, 980, 220))
    for name, place in (("Hall_1", (-850, 1800, 0)), ("Hall_2", (850, 1800, 0)), ("Storage_1", (-850, -1800, 0)), ("Storage_2", (850, -1800, 0))):
        add(unreal.BDSMZombieSpawn, name, place)
    add(unreal.BDSMWeaponBox, "Weapons", (0, 1850, 0))
    for name, y in (("Hall_Lamp", 1000), ("Storage_Lamp", -1000)):
        light(unreal.PointLight, name, (0, y, 350), (0, 0, 0), 30).set_editor_property("light_color", unreal.Color(r=255, g=210, b=165))


LEVELS = {"Example": (example, "/Game/Example/Example", "/Game/Example", "example-map", "Example Map"),
          "Template": (template, "/Game/Levels/Map", "/Game/Materials", "my-map", "My Map"),
          "Zombies": (zombies, "/Game/Levels/Map", "/Game/Materials", "my-map", "My Map")}
build, path, materials_in, map_id, title = LEVELS[sys.argv[1]]
if assets.does_asset_exist(path):
    assets.delete_asset(path)
levels.new_level(path)
concrete = material("M_Concrete", (0.35, 0.34, 0.32), 0.9)
plaster = material("M_Plaster", (0.6, 0.55, 0.45), 0.8)
wood = material("M_Wood", (0.3, 0.17, 0.08), 0.6)
settings = add(unreal.BDSMMapSettings, "Settings", (0, 0, 600))
settings.set_editor_property("id", map_id)
settings.set_editor_property("title", title)
light(unreal.DirectionalLight, "Sun", (0, 0, 800), (-45, 40, 0), 5)
light(unreal.SkyLight, "Sky", (0, 0, 900), (0, 0, 0), 1)
build()
levels.save_current_level()
