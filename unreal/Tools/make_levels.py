"""Makes levels: Example and Template from the engine's basic shapes, and Zombies from Bodycam's assets (facility.py).

It also shows how to build a map with a script. Run it with the name of the level:
  UnrealEditor-Cmd Development.uproject -run=pythonscript -script="/full/path/to/Tools/make_levels.py Example"
The templates are made by make_template.sh.
"""
import pathlib
import sys

import unreal

sys.dont_write_bytecode = True
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import facility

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


class Unreal:
    """Puts what facility.py describes into the level. Needs BDSM's list of the assets, for their sizes."""
    folder = ""

    def __init__(self):
        self.made = {}
        self.boxes = {}

    def add(self, kind, name, place, yaw=0, on=None):
        if name in self.made:
            raise ValueError(f"two things are named {name}")
        actor = self.made[name] = add(kind, name, place, (0, yaw, 0))
        actor.set_folder_path(self.folder)
        if on:
            keep = unreal.AttachmentRule.KEEP_WORLD
            actor.attach_to_actor(self.made[on], "", keep, keep, keep, False)
        return actor

    def box(self, path):
        """The middle and the size of an asset."""
        if path not in self.boxes:
            actor = add(unreal.BDSMGameAsset, "Size", (0, 0, 0))
            if not actor.set_asset(path):
                raise ValueError(f"the list of assets has no {path}")
            self.boxes[path] = [tuple(getattr(actor.get_editor_property(name), axis) for axis in "xyz") for name in ("middle", "size")]
            actors.destroy_actor(actor)
        return self.boxes[path]

    def asset(self, name, path, place, yaw=0, repeat=(1, 1, 1), step=(0, 0, 0), scale=1, solid=True, on=None):
        self.box(path)
        actor = self.add(unreal.BDSMGameAsset, name, place, yaw, on)
        actor.set_editor_property("solid", solid)
        actor.set_editor_property("repeat", unreal.IntVector(*repeat))
        actor.set_editor_property("step", unreal.Vector(*step))
        actor.set_actor_scale3d(unreal.Vector(*(scale if isinstance(scale, tuple) else (scale,) * 3)))
        actor.set_asset(path)
        if name.startswith("gate_"):
            actor.set_editor_property("tags", ["Gate"])

    def box_of(self, kind, name, place, half):
        self.add(kind, name, place).set_editor_property("extent", unreal.Vector(*half))

    def spawn(self, name, place):
        self.add(unreal.BDSMZombieSpawn, name, place)

    def zone(self, name, place, half):
        self.box_of(unreal.BDSMZombieZone, name, place, half)

    def trigger(self, name, place, half):
        self.box_of(unreal.BDSMTrigger, name, place, half)

    def button(self, name, place, text, once, on=None):
        actor = self.add(unreal.BDSMButton, name, place, on=on)
        actor.set_editor_property("text", text)
        actor.set_editor_property("once", once)

    def text(self, name, place, yaw, text, size, colour):
        actor = self.add(unreal.BDSMText, name, place, yaw)
        for key, value in (("text", text), ("size", size), ("colour", unreal.Color(*colour[::-1]))):
            actor.set_editor_property(key, value)

    def light(self, name, place, intensity, radius, colour, on=None, shadows=True):
        component = self.add(unreal.PointLight, name, place, on=on).get_component_by_class(unreal.PointLightComponent)
        component.set_editor_property("mobility", unreal.ComponentMobility.MOVABLE)
        component.set_editor_property("intensity", intensity)
        component.set_editor_property("attenuation_radius", radius)
        component.set_editor_property("cast_shadows", shadows)
        component.set_editor_property("light_color", unreal.Color(*colour[::-1]))

    def weapons(self, name, place, yaw=0):
        self.add(unreal.BDSMWeaponBox, name, place, yaw)

    def start(self, name, place, yaw):
        self.add(unreal.BDSMPlayerStart, name, place, yaw)


def zombies():
    facility.Facility(Unreal()).build()
    # A low evening sun.
    sun.set_editor_property("intensity", 1.2)
    sun.set_editor_property("light_color", unreal.Color(r=255, g=219, b=188))
    sun.get_owner().set_actor_rotation(unreal.Rotator(roll=0, pitch=-25, yaw=40), False)
    sky.set_editor_property("intensity", 0.4)


LEVELS = {"Example": (example, "/Game/Example/Example", "/Game/Example", "example-map", "Example Map"),
          "Template": (template, "/Game/Levels/Map", "/Game/Materials", "my-map", "My Map"),
          "Zombies": (zombies, "/Game/Levels/Map", "/Game/Materials", "my-map", "My Map")}
build, path, materials_in, map_id, title = LEVELS[sys.argv[1]]
if assets.does_asset_exist(path):
    assets.delete_asset(path)
levels.new_level(path)
if build != zombies:
    concrete = material("M_Concrete", (0.35, 0.34, 0.32), 0.9)
    plaster = material("M_Plaster", (0.6, 0.55, 0.45), 0.8)
    wood = material("M_Wood", (0.3, 0.17, 0.08), 0.6)
settings = add(unreal.BDSMMapSettings, "Settings", (0, 0, 600))
settings.set_editor_property("id", map_id)
settings.set_editor_property("title", title)
sun = light(unreal.DirectionalLight, "Sun", (0, 0, 800), (-45, 40, 0), 5)
sky = light(unreal.SkyLight, "Sky", (0, 0, 900), (0, 0, 0), 1)
build()
levels.save_current_level()
