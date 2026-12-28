extends SceneTree
## Shared helpers for the headless tests: resolve the test game folder.
## Priority: RPGMV_GAME env var, then the known sandbox paths.

static func game_dir() -> String:
        var env := OS.get_environment("RPGMV_GAME")
        if env != "" and DirAccess.dir_exists_absolute(env):
                return env
        for p in [
                "/home/z/my-project/game",
                "/home/z/my-project/testgame/game",
                "../game",
        ]:
                if DirAccess.dir_exists_absolute(p):
                        return p
        return ""
