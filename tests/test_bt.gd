extends SceneTree
## Task 1 test: better-terrain integration.
## 1) vendored addon present + autoloadable
## 2) generated TileSet verifies against the REAL plugin code
## 3) the plugin's solver paints regions whose tile shapes match the
##    RPG Maker autotile expectations (connection signature model)
const TestUtil = preload("res://tests/util.gd")


func _init():
        var api = load("res://addons/rpgmv2godot/api/rpgmv2godot.gd").new()
        var err: String = api.open_project(TestUtil.game_dir())
        if err != "":
                print("FAIL open: ", err)
                quit(1)
                return

        # ---- vendored plugin -------------------------------------------------
        var b := RPGMVBetterTerrainCompat.bt()
        if b == null:
                print("FAIL better-terrain vendored instance missing")
                quit(1)
                return
        print("better-terrain instance: ", b.get_class(), " set_cells=", b.has_method("set_cells"))

        # ---- build tileset 2 (Outside) --------------------------------------
        var builder := RPGMVTilesetBuilder.new()
        builder.project = api.project
        var path: String = builder.build(2, "res://out_bt/", {})
        print("builder: ", builder.log_lines)
        if path == "":
                print("FAIL build")
                quit(1)
                return
        var ts: TileSet = load(path)

        # ---- verify against real plugin -------------------------------------
        var report: Dictionary = RPGMVBetterTerrainCompat.verify_tileset(ts)
        print("verify: ok=", report.ok, " terrains=", report.terrains,
                " tiles_with_bt=", report.tiles_with_bt,
                " version=", report.version, " invalid_peering=", report.invalid_peering)
        for p in report.problems:
                print("  problem: ", p)
        if not report.ok:
                print("FAIL verify_tileset")
                quit(1)
                return

        # ---- solver test: paint a floor region ------------------------------
        var tm := TileMapLayer.new()
        tm.tile_set = ts
        root.add_child(tm)

        var floor_name := "A2_00"   # kind 16: first A2 floor autotile
        if RPGMVBetterTerrainCompat.terrain_index(ts, floor_name) < 0:
                floor_name = "A2_01"
        var area := Rect2i(4, 4, 6, 5)
        var paint_err := RPGMVBetterTerrainCompat.paint_area(tm, floor_name, area)
        if paint_err != "":
                print("FAIL paint_area: ", paint_err)
                quit(1)
                return

        var bad := 0
        var region := {}
        for y in range(area.position.y, area.end.y):
                for x in range(area.position.x, area.end.x):
                        region[Vector2i(x, y)] = true
        for y in range(area.position.y, area.end.y):
                for x in range(area.position.x, area.end.x):
                        var c := Vector2i(x, y)
                        var td := tm.get_cell_tile_data(c)
                        if td == null:
                                print("FAIL empty cell at ", c)
                                bad += 1
                                continue
                        var sig: Array = RPGMVBetterTerrainCompat.region_signature(region, x, y)
                        var expected: Array = RPGMVBetterTerrainCompat.shapes_for_signature(0, sig)
                        var shape := int(td.get_custom_data("shape"))
                        if not (shape in expected):
                                print("FAIL shape at ", c, ": got ", shape, " expected one of ", expected)
                                bad += 1
        # interior must be exactly shape 0 (all 8 connections)
        var interior_shape := int(tm.get_cell_tile_data(Vector2i(6, 6)).get_custom_data("shape"))
        print("floor region: mismatches=", bad, " interior_shape=", interior_shape)
        if bad > 0 or interior_shape != 0:
                print("FAIL floor solver")
                quit(1)
                return

        # ---- solver test: paint a wall region ------------------------------
        var wall_name := "A3_00"
        if RPGMVBetterTerrainCompat.terrain_index(ts, wall_name) < 0:
                print("NOTE: A3 sheet absent; skipping wall test")
        else:
                var warea := Rect2i(20, 4, 6, 5)
                var werr := RPGMVBetterTerrainCompat.paint_area(tm, wall_name, warea)
                if werr != "":
                        print("FAIL wall paint: ", werr)
                        quit(1)
                        return
                var wregion := {}
                for y in range(warea.position.y, warea.end.y):
                        for x in range(warea.position.x, warea.end.x):
                                wregion[Vector2i(x, y)] = true
                var wbad := 0
                for y in range(warea.position.y, warea.end.y):
                        for x in range(warea.position.x, warea.end.x):
                                var c := Vector2i(x, y)
                                var td := tm.get_cell_tile_data(c)
                                if td == null:
                                        wbad += 1
                                        continue
                                var sig: Array = RPGMVBetterTerrainCompat.region_signature(wregion, x, y)
                                var expected: Array = RPGMVBetterTerrainCompat.shapes_for_signature(1, sig)
                                var shape := int(td.get_custom_data("shape"))
                                if not (shape in expected):
                                        print("FAIL wall shape at ", c, ": got ", shape, " expected ", expected)
                                        wbad += 1
                print("wall region: mismatches=", wbad)
                if wbad > 0:
                        quit(1)
                        return

        # ---- erase a hole and re-solve --------------------------------------
        var hole := Rect2i(6, 5, 2, 1)
        RPGMVBetterTerrainCompat.erase_area(tm, hole)
        if tm.get_cell_tile_data(Vector2i(6, 5)) != null:
                print("FAIL erase left a tile")
                quit(1)
                return
        # the tile right of the hole must be a re-solved edge shape
        var right_td := tm.get_cell_tile_data(Vector2i(8, 5))
        if right_td != null:
                var shape := int(right_td.get_custom_data("shape"))
                var region2 := region.duplicate()
                for hx in 2:
                        region2.erase(Vector2i(6 + hx, 5))
                var sig2: Array = RPGMVBetterTerrainCompat.region_signature(region2, 8, 5)
                var expected2: Array = RPGMVBetterTerrainCompat.shapes_for_signature(0, sig2)
                if not (shape in expected2):
                        print("FAIL re-solve shape ", shape, " not in ", expected2)
                        quit(1)
                        return

        RPGMVBetterTerrainCompat.free_instance()
        print("TEST-BT OK")
        quit(0)
