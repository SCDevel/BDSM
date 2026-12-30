"""The level of the template for zombies: an underground facility with two floors, an elevator and a courtyard.

It only says what is where, by the names and sizes of Bodycam's assets. `make` puts it there: see Unreal in make_levels.py.
X is east and Y is south, in centimetres. The rooms are made of tiles of 4 by 4 metres.
"""
import math

BUILDING = "/Game/Asylum/Meshes/Building/"
PROPS = "/Game/Asylum/Meshes/Props/"
FURNITURE = PROPS + "Furniture/"
HOSPITAL = "/Game/Hospital_Meshingun/Environment/Asset/Mesh/Props/"
WAREHOUSE = "/Game/Warehouse/Environment/"
CEMETERY = "/Game/Cemetery/"
VILLAGE = "/Game/MedievalVillage/"

FLOOR, PARQUET, HALF_PARQUET = (BUILDING + "Floors/SM_Floor01_" + number for number in ("6", "1", "9"))
CEILING, HALF_CEILING = BUILDING + "SM_Ceiling01_1", BUILDING + "SM_Ceiling01_2"
BARS = BUILDING + "Walls/SM_Jail01_4"
LAMP, CHANDELIER = PROPS + "SM_Lamp03_1", PROPS + "SM_Lamp01_1"
GENERATOR = HOSPITAL + "SM_Generator_01a"
PANEL = HOSPITAL + "SM_LiftPanel_01a"
SCREEN = "/Game/Projector/Props/TVSample/SM_TVSample"
DOOR = PROPS + "SM_ElevatorShaftDoor01"
DOOR_FRAME = HOSPITAL + "Door/SM_Door_Frame_01a"
BOX = WAREHOUSE + "ElectricBox_02/sm_ElectricalBox_02_02"
CRATE = VILLAGE + "Environment/WoodenCrate_01/sm_WoodenCrate_01_01"

TILE = 400
GROUND = 400  # how high the ground floor is above the basement
# A wall can only be seen from its front, so each room has walls of its own. They look into the room, and their
# thickness is outside of it. Between two rooms they stand back to back.
THICK = 20
# How far the large lights reach. They cost the most of all here: with 1,500 instead of 900, a picture takes a quarter longer.
REACH, DIM_REACH = 900, 800
SLOT = 30  # behind the wall at the elevator, for its doors
FACING = {"north": -90, "east": 0, "south": 90, "west": 180}
OUTWARD = {"north": -1, "east": 1, "south": 1, "west": -1}
OPPOSITE = {"north": "south", "south": "north", "east": "west", "west": "east"}
# "#" is a wall, "D" a doorway for one person, "O" one for a gate, "A" an arch.
WALLS = {"#": "SM_Wall01", "D": "SM_WallDoor05", "O": "SM_WallDoor01", "A": "SM_WallDoor04"}


def turned(x, y, yaw):
    angle = math.radians(yaw)
    return x * math.cos(angle) - y * math.sin(angle), x * math.sin(angle) + y * math.cos(angle)


class Facility:
    def __init__(self, make):
        self.make = make
        self.plans = {}

    # Building ------------------------------------------------------------------

    def tiles(self, name, asset, x, y, z, columns, rows):
        """Tiles from the one whose middle is at x, y."""
        self.make.asset(name, asset, (x, y, z), repeat=(columns, rows, 1), step=(TILE, TILE, 0))

    def wall(self, name, side, line, first, z, plan, longer=1):
        """A row of walls on one side of a room, from north to south or west to east, with one letter for each.

        `line` is where the room ends. `longer` stretches a row on the outside of a corner, from its middle.
        """
        self.plans[side, line, z] = first, plan
        yaw = FACING[side]
        middle = first + TILE * (len(plan) - 1) / 2
        line += OUTWARD[side] * THICK
        along_x = side in ("north", "south")
        start = 0
        while start < len(plan):
            end = start
            while end < len(plan) and plan[end] == plan[start]:
                end += 1
            if plan[start] in WALLS:
                # Repeat goes along the wall's own Y.
                from_end = side in ("south", "west")
                at = middle + (first + TILE * (end - 1 if from_end else start) - middle) * longer
                place = (at, line, z) if along_x else (line, at, z)
                self.make.asset(f"{name}_{start + 1}", BUILDING + "Walls/" + WALLS[plan[start]], place, yaw, repeat=(1, end - start, 1), step=(0, TILE, 0), scale=(1, longer, 1))
            start = end

    def annex(self, name, side, line, first, z, count, spawns, roof=True):
        """A dark room behind a doorway, where zombies start: `count` tiles along the outer wall of a room."""
        last = first + TILE * (count - 1)
        beyond = line + OUTWARD[side] * TILE
        middle = (line + beyond) / 2
        ends = (first - TILE / 2, last + TILE / 2)
        along_x = side in ("north", "south")
        columns, rows = (count, 1) if along_x else (1, count)
        x, y = (first, middle) if along_x else (middle, first)
        self.tiles(name + "_Floor", FLOOR, x, y, z, columns, rows)
        self.tiles(name + "_Ceiling", CEILING, x, y, z + GROUND - 2, columns, rows)
        if roof:
            self.tiles(name + "_Roof", FLOOR, x, y, z + GROUND, columns, rows)
        # The other side of the wall with the doorway.
        room_first, plan = self.plans[side, line, z]
        number = round((first - room_first) / TILE)
        self.wall(name + "_Front", OPPOSITE[side], line + OUTWARD[side] * 2 * THICK, first, z, plan[number:number + count])
        self.wall(name + "_Back", side, beyond, first, z, "#" * count)
        for end, facing in zip(ends, ("west", "east") if along_x else ("north", "south")):
            self.wall(f"{name}_{facing.title()}", facing, end, middle, z, "#")
        for number, at in enumerate(spawns, 1):
            self.make.spawn(f"{name}_Zombie_{number}", (at, middle, z) if along_x else (middle, at, z))

    # Things --------------------------------------------------------------------

    def prop(self, name, asset, x, y, z, yaw=0, scale=1, **more):
        """Stands on the height z with the middle of its box at x, y, wherever the mesh has its own centre."""
        middle, size = self.make.box(asset)
        off_x, off_y = turned(middle[0] * scale, middle[1] * scale, yaw)
        self.make.asset(name, asset, (x - off_x, y - off_y, z - (middle[2] - size[2] / 2) * scale), yaw, scale=scale, **more)

    def hanging(self, name, asset, x, y, ceiling):
        middle, size = self.make.box(asset)
        self.make.asset(name, asset, (x - middle[0], y - middle[1], ceiling - middle[2] - size[2] / 2), solid=False)

    def generator(self, number, x, y, z, text, light, wall):
        """With its button, the light that it feeds, and an electrical box on the wall at `wall`."""
        self.prop(f"Generator_{number}", GENERATOR, x, y, z, scale=1.6)
        self.prop(f"Generator_{number}_Box", BOX, x, wall, z + 110, 0 if wall < 0 else 180, solid=False)
        self.make.button(f"generator_{number}", (x, y, z + 105), text, once=False)
        light_x, light_y = light
        if z < GROUND:
            self.hanging(f"Generator_{number}_Lamp", LAMP, light_x, light_y, z + 397)
            height = z + 240
        else:
            self.hanging(f"Generator_{number}_Lamp", CHANDELIER, light_x, light_y, z + 397)
            height = z + 300
        self.make.light(f"light_{number}", (light_x, light_y, height), 14, REACH, (255, 205, 150))

    def screen(self, name, side, line, along, z):
        """A screen with the number of the wave on a wall that ends at `line`, with its middle at the height z."""
        in_x, in_y = {"north": (0, 1), "south": (0, -1), "west": (1, 0), "east": (-1, 0)}[side]

        def off(distance):
            return (line + in_x * distance, along + in_y * distance) if in_x else (along, line + in_y * distance)
        yaw = {"north": 90, "south": -90, "west": 0, "east": 180}[side]
        # Its picture is a test pattern, so that side faces the wall: the back is plain and dark.
        self.make.asset(f"Screen_{name}", SCREEN, (*off(5), z - 49), yaw + 90, solid=False)
        self.make.text(f"screen_{name.lower()}", (*off(14), z), yaw, "GET READY", 27, (255, 110, 10))
        # Lights the words from above, without a reflection for those who look at it.
        self.make.light(f"Screen_{name}_Glow", (*off(60), z + 75), 0.25, 220, (255, 225, 190), shadows=False)

    # The level -----------------------------------------------------------------

    def build(self):
        for part in (self.shell, self.elevator, self.stairs, self.basement, self.ground_floor, self.courtyard):
            self.make.folder = part.__name__.replace("_", " ").capitalize()
            part()
        self.make.folder = "Basement"
        for number, (x, y) in enumerate(((-1400, -100), (-1400, 100), (-1200, -100), (-1200, 100)), 1):
            self.make.start(f"Start_{number}", (x, y, 1), 0)

    def shell(self):
        self.tiles("Basement_Floor", FLOOR, -1600, -800, 0, 9, 5)
        # The floor above it has a hole for the elevator in its middle, and one of half a tile for the stairs.
        for name, asset, height in (("Ground", FLOOR, GROUND), ("Ground_Parquet", PARQUET, GROUND), ("Basement_Ceiling", CEILING, GROUND - 2)):
            self.tiles(name + "_North", asset, -1600, -800, height, 9, 2)
            self.tiles(name + "_West", asset, -1600, 0, height, 4, 1)
            self.tiles(name + "_East", asset, 400, 0, height, 4, 1)
            self.tiles(name + "_South", asset, -1600, 400, height, 9, 1)
            self.tiles(name + "_South_West", asset, -1600, 800, height, 6, 1)
            self.tiles(name + "_South_East", asset, 1200, 800, height, 2, 1)
        self.make.asset("Ground_At_Stairs", HALF_PARQUET, (800, 600, GROUND))
        self.make.asset("Basement_Ceiling_At_Stairs", HALF_CEILING, (800, 600, GROUND - 2))
        self.tiles("Ground_Ceiling", CEILING, -1600, -800, 2 * GROUND - 2, 9, 5)
        # Also above the dark rooms around it.
        self.tiles("Roof", FLOOR, -2000, -800, 2 * GROUND, 11, 6)
        for name, z, north, middle in (("Basement", 0, "##D######", "O#.##"), ("Ground", GROUND, "######O##", "#A.A#")):
            self.wall(name + "_Wall_North", "north", -1000, -1600, z, north)
            self.wall(name + "_Wall_South", "south", 1000, -1600, z, "##D####D#")
            self.wall(name + "_Wall_West", "west", -1800, -800, z, "#D#D#")
            self.wall(name + "_Wall_East", "east", 1800, -800, z, "#D#D#")
            self.wall(name + "_Middle_West", "east", -THICK, -800, z, middle)
            self.wall(name + "_Middle_East", "west", THICK, -800, z, middle)
            # The shaft of the elevator, seen from the rooms and through the open door of the cabin. To the east,
            # the doors slide between two walls: SLOT is the room between them.
            self.wall(name + "_Shaft_North", "south", -200 - THICK, SLOT / 2 + 10, z, "#", 1.1 + (SLOT + 20) / 400)
            self.wall(name + "_Shaft_South", "north", 200 + THICK, SLOT / 2 + 10, z, "#", 1.1 + (SLOT + 20) / 400)
            self.wall(name + "_Shaft_West", "east", -200 - THICK, 0, z, "#", 1.1)
            self.wall(name + "_Shaft_East", "west", 200 + 2 * THICK + SLOT, 0, z, "D", 1.1)
            self.wall(name + "_Shaft_Inside", "east", 200, 0, z, "D")

        # The sun shines through the back of a wall, so one row around everything faces it.
        for z in (0, GROUND):
            for name, side, line, first, count, length in (("West", "east", -2220, -3200, 12, 4840), ("East", "west", 2220, -3200, 12, 4840),
                                                           ("North", "south", -3420, -2000, 11, 4440), ("South", "north", 1420, -2000, 11, 4440)):
                self.wall(f"Outside_{name}_{z}", side, line, first, z, "#" * count, length / (count * TILE))

    def elevator(self):
        """The cabin is one object that moves; the panel, the button and the light are attached to it."""
        self.make.asset("elevator", PROPS + "SM_Elevator01", (33, 0, 0), 180)
        self.make.asset("Elevator_Panel", PANEL, (100, -148, 130), 90, solid=False, on="elevator")
        self.make.button("elevator_button", (100, -138, 130), "ELEVATOR: NO POWER", once=False, on="elevator")
        self.make.light("Elevator_Light", (33, 0, 205), 5, 400, (255, 225, 190), on="elevator", shadows=False)
        front = 200 + 2 * THICK + SLOT
        for name, z in (("basement", 0), ("ground", GROUND)):
            # Each floor has a door with two halves that slide into the wall, and a frame around the opening of 142 by 237.
            slot = 200 + THICK + SLOT / 2
            self.make.asset(f"door_{name}_left", DOOR, (slot, 0, z - 3), 180, scale=(1, 0.8, 1.14))
            self.make.asset(f"door_{name}_right", DOOR, (slot, 0, z - 3), scale=(1, 0.8, 1.14))
            self.make.asset(f"Door_Frame_{name}", DOOR_FRAME, (front + 3, 70 * 1.18, z), scale=(1, 1.18, 1.06), solid=False)
            self.make.asset(f"Call_Panel_{name}", PANEL, (front, -140, z + 130), solid=False)
            self.make.button("call_" + name, (front + 12, -140, z + 130), "ELEVATOR: NO POWER", once=False)

    def stairs(self):
        self.make.asset("Stairs", "/Game/AbandonedBuildings/Models/SM_stairs1", (512, 900, 3))
        for number, (x, y, yaw) in enumerate(((700, 800, 90), (900, 800, 90), (600, 900, 0)), 1):
            self.prop(f"Stairs_Bars_{number}", BARS, x, y, GROUND, yaw)
        self.prop("gate_stairs", BARS, 1000, 900, GROUND)

    def basement(self):
        self.annex("Basement_West", "west", -1800, -400, 0, 3, (-60, 60), roof=False)
        self.annex("Basement_East", "east", 1800, -400, 0, 3, (0,), roof=False)
        self.annex("Basement_North_West", "north", -1000, -1200, 0, 2, (-1320,))
        self.annex("Basement_South_West", "south", 1000, -1200, 0, 2, (-1320,), roof=False)
        self.annex("Basement_South_East", "south", 1000, 1200, 0, 2, (1720,), roof=False)
        # The start has two ways more, until the east side opens. A new area begins with few of them: it is hard enough.
        self.make.zone("basement_west", (-1100, 0, 200), (1100, 1000, 200))
        self.make.zone("basement_west_sides", (-900, 0, 200), (900, 1400, 200))
        self.make.zone("basement_east", (1100, 0, 200), (1100, 1400, 200))
        self.prop("gate_east", BARS, 0, -800, 0)

        self.generator(1, -1600, -850, 0, "START GENERATOR 1", (-1200, -500), -985)
        self.generator(2, -1600, 850, 0, "GENERATOR 2: FROM WAVE 2", (-1200, 500), 985)
        self.generator(3, 1600, -850, 0, "GENERATOR 3: FROM WAVE 3", (1100, -500), -985)
        self.generator(4, 1600, 850, 0, "GENERATOR 4: FROM WAVE 4", (1100, 450), 985)
        self.make.weapons("Weapons_1", (-1200, -955, 1))
        self.make.weapons("Weapons_2", (-1200, 955, 1), 180)
        self.make.weapons("Weapons_3", (1755, 0, 1), 90)
        for name, place in (("West", (-450, 0, 250)), ("East", (700, 0, 250))):
            self.make.light("Emergency_Light_" + name, place, 6, DIM_REACH, (255, 70, 45))
            self.hanging("Emergency_Lamp_" + name, LAMP, place[0], place[1], 397)

        self.screen("Basement_West", "east", -THICK, 620, 215)
        self.screen("Basement_East", "west", THICK, -500, 215)
        self.prop("Workbench_West", WAREHOUSE + "Workbench_01/sm_Workbench_01_01", -75, 650, 0, 90)
        self.prop("Workbench_East", WAREHOUSE + "WorkBench_02/sm_WorkBench_02_02", 80, 700, 0, 90)
        shelf = "/Game/AtmosphericHouse/Meshes/Meshes_props/Furniture/SM_Shelf_metal_standing"
        for number, y in enumerate((-290, -420, -540), 1):
            self.prop(f"Shelf_{number}", shelf, -46, y, 0)
        self.prop("Tool_Rack", HOSPITAL + "Rack/SM_Rack_05a", 200, 975, 0, 180)
        for number, (x, y, yaw) in enumerate(((-850, 120, 10), (-760, 190, 70), (1250, -190, 25), (1180, 260, -15)), 1):
            self.prop(f"Crate_{number}", CRATE, x, y, 0, yaw)
        for name, x in (("West", -1750), ("East", 50)):
            self.make.asset("Pipe_" + name, PROPS + "SM_Pipe01_1", (x, -978, 365), repeat=(18 if name == "West" else 17, 1, 1), step=(100, 0, 0), solid=False)

    def ground_floor(self):
        z = GROUND
        self.annex("Lounge_West", "west", -1800, -400, z, 3, (0,), roof=False)
        self.annex("Reception_East", "east", 1800, -400, z, 3, (0,), roof=False)
        self.annex("Lounge_South", "south", 1000, -1200, z, 2, (-1320,), roof=False)
        self.annex("Reception_South", "south", 1000, 1200, z, 2, (1720,), roof=False)
        self.make.zone("lounge", (-1100, 0, z + 200), (1100, 1400, 200))
        self.make.zone("reception", (1100, 200, z + 200), (1100, 1200, 200))
        self.prop("gate_exit", BARS, 800, -1020, z, 90)

        self.generator(5, -1600, 850, z + 5, "START GENERATOR 5", (-1000, 0), 985)
        self.generator(6, 1600, -850, z + 5, "START GENERATOR 6", (1000, -350), -985)
        self.make.weapons("Weapons_4", (-1300, -955, z + 6))
        self.make.weapons("Weapons_5", (1600, 955, z + 6), 180)
        for name, place in (("Lounge", (-450, 0, z + 250)), ("Reception", (700, 250, z + 250))):
            self.make.light("Emergency_Light_" + name, place, 6, DIM_REACH, (255, 70, 45))
            self.hanging("Emergency_Lamp_" + name, LAMP, place[0], place[1], z + 397)

        self.screen("Lounge", "east", -THICK, 800, z + 230)
        self.screen("Reception", "west", THICK, -800, z + 230)

        z += 5  # on the parquet
        self.prop("Sofa_1", PROPS + "SM_LeatherSofa01", -1000, -200, z, 180)
        self.prop("Sofa_2", PROPS + "SM_LeatherSofa01", -1190, 0, z, 90)
        self.prop("Lounge_Table", FURNITURE + "SM_Desk01_5", -1000, 10, z, scale=0.65)
        self.prop("Lounge_Chair", PROPS + "SM_LeatherChair01", -800, 60, z, -70)
        self.prop("Clock", PROPS + "SM_TableClock01", -1000, 10, z + 60, 160, solid=False)
        self.prop("Bookcase_1", FURNITURE + "SM_Locker01_1", -1765, -75, z, -90)
        self.prop("Bookcase_2", FURNITURE + "SM_Locker01_1", -1765, 75, z, -90)
        self.prop("Cabinet", FURNITURE + "SM_Locker01_6", -300, 968, z, 180)
        for number, y in enumerate((-100, 100), 1):
            self.prop(f"Reception_Desk_{number}", FURNITURE + "SM_ReceptionDesk01_1", 1000, y, z)
        self.prop("Reception_Desk_3", FURNITURE + "SM_ReceptionDesk01_2", 1000, 215, z)
        self.prop("Reception_Lamp", PROPS + "SM_Lamp02_1", 1000, -120, z + 130, scale=0.7, solid=False)
        self.prop("Reception_Cabinet", FURNITURE + "SM_Locker01_6", 1768, 0, z, 90)
        self.prop("Bench_1", PROPS + "SM_Chair02_2", 60, -800, z, 90)
        self.prop("Bench_2", PROPS + "SM_Chair02_2", 60, 800, z, 90)

    def courtyard(self):
        z = GROUND
        self.tiles("Courtyard_Base", FLOOR, -1600, -2800, z - 2, 9, 5)
        # Dirt of 2 by 2 metres, twice as large.
        self.make.asset("Courtyard_Dirt", CEMETERY + "Environment/Ground_04/sm_Ground_04_01_tile", (-1800, -2600, z + 2), repeat=(9, 5, 1), step=(200, 200, 0), scale=2, solid=False)
        self.wall("Courtyard_Wall_North", "north", -3000, -1600, z, "##D###D##")
        self.wall("Courtyard_Wall_West", "west", -1800, -2800, z, "#####")
        self.wall("Courtyard_Wall_East", "east", 1800, -2800, z, "##D##")
        # The outside of the building, as wide as its dark rooms.
        self.wall("Courtyard_Wall_South", "south", -1000 - 2 * THICK, -2000, z, "#######O###")
        # Without this, the sun shines in between the roof and the outside.
        self.make.asset("Roof_Edge", FLOOR, (-2000, -1030, 2 * GROUND), repeat=(11, 1, 1), step=(TILE, 0, 0), scale=(1, 0.15, 1))
        self.annex("Courtyard_North_West", "north", -3000, -1200, z, 2, (-1320,))
        self.annex("Courtyard_North_East", "north", -3000, 800, z, 2, (1320,))
        self.annex("Courtyard_East", "east", 1800, -2400, z, 2, (-2520,))
        self.make.zone("courtyard", (0, -2200, z + 200), (2200, 1200, 200))
        self.make.trigger("courtyard_entered", (0, -2000, z + 100), (1790, 900, 100))

        self.screen("Courtyard", "south", -1000 - 2 * THICK, -400, z + 230)
        self.prop("Fountain", "/Game/Rome/Environment/Fountain_01/sm_Fountain_01_03", 0, -2000, z)
        path = CEMETERY + "Environment/Path_01/sm_Path_01_04"
        number = 0
        ways = [(x, y, 90) for y in (-2600, -1400) for x in (-600, -300, 0, 300, 600)]
        ways += [(x, y, 0) for x in (-800, 800) for y in (-2600, -2300, -2000, -1700, -1400)] + [(800, -1130, 0)]
        for x, y, yaw in ways:
            number += 1
            self.prop(f"Path_{number}", path, x, y, z - 12, yaw, solid=False)
        leaves = {"Birch": VILLAGE + "Foliage/Birch_01/sm_Birch_01_02", "Dead_Tree": CEMETERY + "Foliage/TreeDead_01/sm_TreeDead_01_02",
                  "Tree": CEMETERY + "Foliage/TreeSmall_01/sm_TreeSamll_01_01", "Bush": CEMETERY + "Foliage/Bush_01/sm_Bush_01_03"}
        for number, (kind, x, y, yaw) in enumerate((
                ("Birch", -1350, -2700, 0), ("Birch", 1380, -2680, 120), ("Birch", 1350, -1350, 210), ("Dead_Tree", -1400, -1650, 60),
                ("Tree", -500, -2850, 30), ("Tree", 450, -2830, 200), ("Tree", 200, -1170, 75),
                ("Bush", -1600, -2150, 0), ("Bush", -1100, -2850, 80), ("Bush", 1100, -2850, 40), ("Bush", 1620, -1700, 10), ("Bush", 480, -1100, 150),
                ("Bush", -480, -2250, 200), ("Bush", 470, -1760, 300)), 1):
            self.make.asset(f"{kind}_{number}", leaves[kind], (x, y, z - 3), yaw, solid=kind != "Bush")
        for number, (x, y, yaw) in enumerate(((0, -2790, 180), (-1010, -2000, 90), (1010, -2000, -90)), 1):
            self.prop(f"Garden_Bench_{number}", CEMETERY + "Environment/Bench_01/sm_Bench_01_01", x, y, z, yaw)
