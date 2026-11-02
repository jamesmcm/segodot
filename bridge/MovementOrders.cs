using System;
using System.Collections.Generic;
using WindowsApplication1;

namespace Segodot.Bridge
{
    // A planner requests one bounded engine action at a time. No AP, movement,
    // terrain or logistics rules are implemented here: the original controllers
    // construct predictions and accept/reject the actual move.
    internal static class MovementOrders
    {
        internal static string UnitKey(GameClass game, int index)
        {
            var unit = game.Data.UnitObj[index];
            if (unit.Historical >= 0 && unit.Historical <= game.Data.HistoricalUnitCounter)
                return unit.Regime + ":h:" + game.Data.HistoricalUnitObj[unit.Historical].ID + ":" + unit.HistoricalSubPart;
            // Legacy/scenario formations have no historical identity. Fail closed
            // if a rename or subformation replacement makes their identity uncertain.
            return unit.Regime + ":u:" + index + ":" + unit.Name + ":" + (unit.SFCount >= 0 ? unit.SFList[0] : -1);
        }

        private static int Validate(GameClass game, Form1 form, Dictionary<string, object> request)
        {
            if (!GameAdapter.Ready(game, form) || NativeDialogs.HasActive || game.EditObj.OrderType != 0)
                throw new BridgeError("not_ready", "Finish the current order or dialog before using planned movement.");
            if (Workspace.Text(request, "context") != Workspace.Context(game))
                throw new BridgeError("stale_context", "The campaign or active turn changed; refresh the plan.");
            int index = GameAdapter.Argument(request, "unit", -1);
            if (index < 0 || index > game.Data.UnitCounter) throw new BridgeError("invalid_argument", "Invalid formation.");
            var unit = game.Data.UnitObj[index];
            if (unit == null || unit.Regime != game.Data.Turn || unit.PreDef != -1 || unit.X < 0 || unit.Y < 0 || unit.OnBoard >= 0)
                throw new BridgeError("invalid_argument", "Select an owned, deployed formation.");
            if (Workspace.Text(request, "unit_key") != UnitKey(game, index)
                || GameAdapter.Argument(request, "origin_x", -1) != unit.X || GameAdapter.Argument(request, "origin_y", -1) != unit.Y
                || GameAdapter.Argument(request, "map", -1) != unit.Map)
                throw new BridgeError("stale_context", "Formation identity or position changed; refresh the plan.");
            var map = game.Data.MapObj[unit.Map];
            if (unit.Map != 0)
                throw new BridgeError("order_unavailable", "Planned movement currently supports the original game's main map only.");
            int x = GameAdapter.Argument(request, "x", -1), y = GameAdapter.Argument(request, "y", -1);
            if (x < 0 || y < 0 || x > map.MapWidth || y > map.MapHeight)
                throw new BridgeError("invalid_argument", "Waypoint is outside the map.");
            if (game.EditObj.SetViewMode2 != 0)
                throw new BridgeError("not_ready", "Return to the map before advancing planned orders.");
            return index;
        }

        private static bool Flag(Dictionary<string, object> request, string key, bool fallback)
        {
            object value;
            return request.TryGetValue(key, out value) && value is bool ? (bool)value : fallback;
        }

        private static string Unsafe(GameClass game, int mapIndex, int x, int y, bool stopNearEnemies)
        {
            var hex = game.Data.MapObj[mapIndex].HexObj[x, y];
            if (game.Data.ShrowdOn && hex.get_SeeNow(game.Data.Turn) < 1) return "Route enters an unrevealed hex.";
            if (hex.Regime >= 0 && !game.HandyFunctionsObj.IsAlliedOrSelf(game.Data.Turn, hex.Regime))
                return "Route enters territory outside your alliance.";
            // Use observer-filtered contacts only. Never disclose hidden enemies or
            // quietly use their positions when deciding whether a plan is safe.
            for (int i = 0; i <= game.Data.UnitCounter; i++)
            {
                var other = game.Data.UnitObj[i];
                if (other == null || other.PreDef != -1 || other.Map != mapIndex || other.X < 0 || other.OnBoard >= 0
                    || other.Regime < 0 || game.HandyFunctionsObj.IsAlliedOrSelf(game.Data.Turn, other.Regime)
                    || game.HandyFunctionsObj.CanWeSeeUnit(i, game.Data.Turn) <= 0) continue;
                if (other.X == x && other.Y == y) return "An enemy contact blocks the route.";
                if (!stopNearEnemies) continue;
                for (int facing = 1; facing <= 6; facing++)
                {
                    var adjacent = game.HandyFunctionsObj.HexNeighbour(x, y, mapIndex, facing);
                    if (adjacent.onmap && adjacent.x == other.X && adjacent.y == other.Y)
                        return "Enemy contact near the route; review before continuing.";
                }
            }
            return "";
        }

        private static List<int[]> Path(GameClass game, int index, int x, int y)
        {
            var unit = game.Data.UnitObj[index];
            AITheater theater = null;
            game.HandyFunctionsObj.MakeMovePrediction(index, unit.X, unit.Y, unit.Map,
                true, false, false, false, false, 9000, false, true, false, false, false, false, false, -1, false, false, ref theater);
            var path = new List<int[]>();
            if (game.EditObj.TempValue[unit.Map].Value[x, y] >= 9999) return path;
            var map = game.Data.MapObj[unit.Map];
            int limit = (map.MapWidth + 1) * (map.MapHeight + 1);
            var seen = new HashSet<int>();
            while (path.Count <= limit)
            {
                if (x < 0 || y < 0 || x > map.MapWidth || y > map.MapHeight || !seen.Add(x + y * (map.MapWidth + 1)))
                    return new List<int[]>();
                path.Add(new[] { x, y, game.EditObj.TempValue[unit.Map].Value[x, y] });
                if (x == unit.X && y == unit.Y) { path.Reverse(); return path; }
                var from = game.EditObj.TempCameFrom[unit.Map].Value[x, y];
                if (!from.onmap || from.map != unit.Map) return new List<int[]>();
                x = from.x; y = from.y;
            }
            return new List<int[]>();
        }

        internal static object Run(GameClass game, Form1 form, Dictionary<string, object> request, bool execute)
        {
            if (!Workspace.AllowWrite)
                throw new BridgeError("read_only", "Movement prediction requires the engine's writable movement controller.");
            int index = Validate(game, form, request);
            int selected = game.EditObj.UnitSelected, oldX = game.SelectX, oldY = game.SelectY, oldMap = game.EditObj.MapSelected;
            int x = GameAdapter.Argument(request, "x", -1), y = GameAdapter.Argument(request, "y", -1);
            string mode = Workspace.Text(request, "mode");
            if (mode != "normal" && mode != "strategic") throw new BridgeError("invalid_argument", "Unknown movement mode.");
            bool strategic = mode == "strategic";
            var unit = game.Data.UnitObj[index];
            int originX = unit.X, originY = unit.Y, beforeAP = game.HandyFunctionsObj.GetLowestAp(index);
            var path = new List<int[]>();
            string status = "ready", reason = Unsafe(game, unit.Map, x, y, strategic && Flag(request, "stop_near_enemies", true));
            int cost = -1, capacity = -1, required = -1;
            try
            {
                if (x == unit.X && y == unit.Y) status = "arrived";
                else if (reason.Length > 0) status = "blocked";
                else if (strategic)
                {
                    Workspace.BeginPlannedMove(game, form, index, true);
                    if (game.EditObj.OrderType != 18)
                    { status = "waiting"; reason = "The engine cannot enable strategic movement for this formation now."; }
                    else
                    {
                        required = game.HandyFunctionsObj.GetUnitWeight(index, includeexcessweight: false, includeLisWeight: true);
                        capacity = game.EditObj.TempValue[unit.Map].Value[x, y];
                        if (capacity < required || game.Data.LandscapeTypeObj[game.Data.MapObj[unit.Map].HexObj[x, y].LandscapeType].IsSea)
                        { status = "waiting"; reason = "Waiting for sufficient logistics or an available strategic route."; }
                        else if (execute) Workspace.ClickPlannedHex(game, form, x, y, unit.Map);
                    }
                }
                else
                {
                    Workspace.BeginPlannedMove(game, form, index, false);
                    if (execute && request.ContainsKey("step_x") && request.ContainsKey("step_y"))
                    {
                        int nx = GameAdapter.Argument(request, "step_x", -1), ny = GameAdapter.Argument(request, "step_y", -1);
                        bool adjacent = false;
                        for (int facing = 1; facing <= 6; facing++)
                        {
                            var neighbor = game.HandyFunctionsObj.HexNeighbour(unit.X, unit.Y, unit.Map, facing);
                            if (neighbor.onmap && neighbor.x == nx && neighbor.y == ny) adjacent = true;
                        }
                        if (!adjacent) throw new BridgeError("invalid_argument", "A planned step must be adjacent to its formation.");
                        path.Add(new[] { unit.X, unit.Y, 0 });
                        path.Add(new[] { nx, ny, game.EditObj.TempValue[unit.Map].Value[nx, ny] });
                    }
                    else path = Path(game, index, x, y);
                    if (path.Count < 2) { status = "blocked"; reason = "The original pathfinder found no movement route."; }
                    else
                    {
                        cost = path[path.Count - 1][2];
                        // Never export a route through hidden terrain. The destination
                        // and each displayed segment must belong to the permitted view.
                        foreach (var cell in path)
                        {
                            string problem = Unsafe(game, unit.Map, cell[0], cell[1], false);
                            if (problem.Length > 0) { status = "blocked"; reason = problem; path.Clear(); cost = -1; break; }
                        }
                        if (status == "ready")
                        {
                            reason = Unsafe(game, unit.Map, path[1][0], path[1][1], Flag(request, "stop_near_enemies", true));
                            if (reason.Length > 0) status = "blocked";
                            else if (execute)
                            {
                                int nx = path[1][0], ny = path[1][1];
                                Workspace.BeginPlannedMove(game, form, index, false);
                                if (game.EditObj.OrderType != 1 || game.EditObj.TempValue[unit.Map].Value[nx, ny] >= 9999
                                    || game.EditObj.TempValue[unit.Map].Value[nx, ny] > game.HandyFunctionsObj.GetLowestAp(index))
                                { status = "waiting"; reason = "Waiting for movement points or the next engine-valid step."; }
                                else Workspace.ClickPlannedHex(game, form, nx, ny, unit.Map);
                            }
                        }
                    }
                }
                if (execute && (unit.X != originX || unit.Y != originY)) status = unit.X == x && unit.Y == y ? "arrived" : "moved";
                else if (execute && status == "ready") { status = "blocked"; reason = "The original controller did not accept the move; review the order."; }
            }
            finally
            {
                if (GameAdapter.Ready(game, form) && !NativeDialogs.HasActive)
                    Workspace.RestorePlannedSelection(game, form, selected, oldX, oldY, oldMap);
            }
            return GameAdapter.Obj("status", status, "reason", reason, "unit", index, "unit_key", UnitKey(game, index),
                "mode", strategic ? "strategic" : "normal", "x", unit.X, "y", unit.Y, "path", path,
                "cost", cost, "ap", game.HandyFunctionsObj.GetLowestAp(index), "ap_spent", Math.Max(0, beforeAP - game.HandyFunctionsObj.GetLowestAp(index)),
                "available_capacity", capacity, "required_capacity", required, "context", Workspace.Context(game));
        }
    }
}
