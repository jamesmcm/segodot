using System;
using System.Collections.Generic;
using WindowsApplication1;

namespace Segodot.Bridge
{
    // This adapter deliberately targets one inspected build; actions use original controllers.
    internal static class GameAdapter
    {
        internal const string SupportedVersion = "1.0.9669.24910";
        internal const string SupportedHash = "50a932e6f9f097452f2cdbc6bb5d22eb03263d469daf814553800cb42e855cd7";
        internal static readonly string[] Commands = { "get_native_ui", "native_action", "get_render_manifest", "get_live_reports", "get_audio_events", "get_ui_events", "get_runtime_info", "get_world_summary", "get_snapshot", "get_hex_details",
            "get_native_history", "get_map_preview", "get_ui_frame", "get_map_tiles", "get_map_counters", "get_systems", "get_operation", "load_save", "get_cinematic_frame",
            "ui_input", "open_system", "select_unit", "move_unit", "get_dialog", "dialog_action", "resize_canvas", "set_audio",
            "get_movement_preview", "planned_move_step", "get_frontend_state", "set_frontend_state", "get_unit_guidance", "get_management_catalog" };
        private static long sequence;

        internal static Dictionary<string, object> Obj(params object[] pairs)
        {
            var value = new Dictionary<string, object>();
            for (int i = 0; i < pairs.Length; i += 2) value.Add((string)pairs[i], pairs[i + 1]);
            return value;
        }

        internal static bool Busy(GameClass game, Form1 form)
        {
            return form.Buisy || game.AIThreadRunning || game.se1ThreadRunning || game.delegateRunning
                || game.EditObj.systemPopup;
        }

        // Menus and the human START TURN screen accept input while Data.InTurn is false.
        // Use simulation activity to disable the canvas; InTurn only gates semantic map orders.
        internal static bool PresentationBusy(GameClass game)
        {
            int player = game.Data.Turn;
            return Workspace.Loading || game.AIThreadRunning || game.se1ThreadRunning || game.delegateRunning
                || game.EditObj.systemPopup || (player >= 0 && player <= game.Data.RegimeCounter
                    && game.Data.RegimeObj[player] != null && game.Data.RegimeObj[player].AI);
        }

        internal static bool Ready(GameClass game, Form1 form)
        {
            string screen = form.Screeny == null ? "" : form.Screeny.GetType().Name;
            int player = game.Data.Turn;
            return !Workspace.Loading && !game.EditObj.BattleTimerActive && !Busy(game, form) && (screen == "PlayScreenClass" || screen == "PlayScreenClass2")
                && game.Data.InTurn && player >= 0 && player <= game.Data.RegimeCounter
                && game.Data.RegimeObj[player] != null && !game.Data.RegimeObj[player].AI;
        }

        internal static object Execute(GameClass game, Form1 form, Dictionary<string, object> request)
        {
            string command = Convert.ToString(request["command"]);
            if (command == "get_native_ui") return NativeUi.Get(game, form);
            if (command == "get_movement_preview") return MovementOrders.Run(game, form, request, false);
            if (command == "get_frontend_state") return FrontendState.Get(game);
            if (command == "get_management_catalog") return ManagementCatalog.Get(game, form, request);
            if (command == "get_unit_guidance") return UnitGuidance.Get(game, form, request);
            if (command == "get_map_preview") return NativePreview.Get(game, form);
            if (command == "get_render_manifest") return RenderManifest.Get(game, form);
            if (command == "get_live_reports") return ReportFeed.Query(request);
            if (command == "get_runtime_info")
            {
                var fonts = new List<object>();
                foreach (var field in typeof(GameClass).GetFields())
                    if (field.FieldType == typeof(System.Drawing.Font))
                    {
                        var font = field.GetValue(game) as System.Drawing.Font;
                        if (font != null) fonts.Add(Obj("field", field.Name, "family", font.Name, "size", font.Size));
                    }
                var graphics = new List<object>();
                for (int i = 0; i <= game.Data.LandscapeTypeCounter; i++)
                {
                    var terrain = game.Data.LandscapeTypeObj[i];
                    graphics.Add(Obj("index", i, "texture", terrain.UsePreHexTexture, "texture_file", terrain.PreHexTextureFileName,
                        "texture_id", terrain.PreHexTextureID,
                        "loaded_texture", terrain.PreHexTextureID >= 0 ? BitmapStore.GetFileName(terrain.PreHexTextureID) : "",
                        "cache_hash", terrain.PreHexTextureID >= 0 && BitmapStore.simpleByteCacheObj[terrain.PreHexTextureID] != null
                            ? HashArray(BitmapStore.simpleByteCacheObj[terrain.PreHexTextureID].cacheBig) : ""));
                }
                return Obj("backend", LibraryRuntime.Enabled ? "mono-library" : "proton",
                    "order_type",game.EditObj.OrderType,"order_unit",game.EditObj.OrderUnit,"order_card_slot",game.EditObj.DoCardSlot,"group_move_count",game.EditObj.tempGroupMoveCounter,
                    "counter_invalidations",CounterSprites.Invalidations,"counter_last_invalidation",CounterSprites.LastInvalidation,
                    "table_queries",NativeTableLookup.Queries,"table_parsed_cells",NativeTableLookup.ParsedCells,
                    "counter_body_changes",CounterSprites.BodyChanges,"counter_style_changes",CounterSprites.StyleChanges,"counter_view_changes",CounterSprites.LastViewChanges,
                    "controller_timings", NativeProfile.Query(), "deferred_collections", DeferredCollections.Requests, "idle_collections", DeferredCollections.Collections, "counter_builds", CounterSprites.Built, "counter_reuses", CounterSprites.Reused, "save_dir", game.AppPath_SAVEGAMES,
                    "dlc_oceans", game.CheckDLCpresent(2), "dlc_republica", game.CheckDLCpresent(3),
                    "vidcom_groups", game.CustomBitmapObj.seNewGfxVidcomCounter + 1,
                    "vidcom_enabled", game.HandyFunctionsObj.useNewGfxVidcom(),
                    "document_cache_hits", NativeDocuments.Hits, "documents_parsed", NativeDocuments.Parsed,
                    "fonts", fonts, "font_families", Array.ConvertAll(game.FontCol.Families, f => f.Name),
                    "whitehex_hash", HashArray(BitmapStore.simpleByteCacheObj[game.WHITEHEX]?.singleCacheBig), "texture_rule", game.Data.RuleVar[998], "terrain_graphics", graphics, "skip_detail", game.EditObj.skipGfxDetail, "empire_style", game.EmpireStyle, "dpi", new[] { DrawMod.DPIx, DrawMod.DPIy });
            }
            if (command == "get_dialog") return NativeDialogs.Query();
            if (command == "dialog_action")
            {
                return NativeDialogs.Respond(request);
            }
            if (command == "get_world_summary") return Summary(game, form);
            if (command != "get_snapshot" && command != "get_hex_details")
                return Workspace.Dispatch(game, form, request);
            if (!Ready(game, form))
                throw new BridgeError("not_ready", "Load a save and enter a human player's turn in the original game.");
            int mapIndex = Argument(request, "map", game.EditObj.MapSelected);
            if (mapIndex < 0 || mapIndex > game.Data.MapCounter || mapIndex >= game.Data.MapObj.Length
                || game.Data.MapObj[mapIndex] == null)
                throw new BridgeError("invalid_argument", "Map index is out of bounds.");
            var map = game.Data.MapObj[mapIndex];
            if (command == "get_hex_details")
            {
                int x = Argument(request, "x", -1), y = Argument(request, "y", -1);
                if (x < 0 || y < 0 || x >= map.HexObj.GetLength(0) || y >= map.HexObj.GetLength(1))
                    throw new BridgeError("invalid_argument", "Hex coordinates are out of bounds.");
                return Obj("map", mapIndex, "round", game.Data.Round, "player_regime", game.Data.Turn,
                    "context", Workspace.Context(game), "logistics", LogisticsOverlay.Inspect(game, map.HexObj[x, y]),
                    "hex", Hex(game, map.HexObj[x, y], x, y, mapIndex), "units", Units(game, mapIndex, x, y));
            }
            return Snapshot(game, form, mapIndex);
        }

        private static string HashArray(Array array)
        {
            if (array == null) return "";
            byte[] bytes = new byte[Buffer.ByteLength(array)]; Buffer.BlockCopy(array, 0, bytes, 0, bytes.Length);
            using (var sha = System.Security.Cryptography.SHA256.Create()) return Convert.ToBase64String(sha.ComputeHash(bytes));
        }

        internal static int Argument(Dictionary<string, object> request, string key, int fallback)
        {
            object value;
            if (!request.TryGetValue(key, out value)) return fallback;
            if (!(value is int)) throw new BridgeError("invalid_argument", key + " must be an integer.");
            return (int)value;
        }

        internal static object Summary(GameClass game, Form1 form)
        {
            if (Workspace.Loading) return Obj("ready", false, "loading", true, "load_phase", game.EditObj.LoadString,
                "screen", form.Screeny.GetType().Name, "capabilities", Commands, "read_only", !Workspace.AllowWrite);
            var maps = new List<object>();
            for (int i = 0; i <= game.Data.MapCounter && i < game.Data.MapObj.Length; i++)
            {
                var map = game.Data.MapObj[i];
                if (map != null && map.HexObj != null)
                    maps.Add(Obj("index", i, "name", map.Name, "width", map.HexObj.GetLength(0),
                        "height", map.HexObj.GetLength(1), "wrap_x", map.MapLoop));
            }
            return Obj("game_version", typeof(GameClass).Assembly.GetName().Version.ToString(),
                "round", game.Data.Round, "player_regime", game.Data.Turn, "in_turn", game.Data.InTurn,
                "ready", Ready(game, form), "screen", form.Screeny == null ? "" : form.Screeny.GetType().Name,
                "regime_count", game.Data.RegimeCounter + 1, "maps", maps,
                "context", Workspace.Context(game), "graphics_revision", Workspace.GraphicsRevision,
                "capabilities", Commands, "read_only", !Workspace.AllowWrite);
        }

        private static object Snapshot(GameClass game, Form1 form, int mapIndex)
        {
            var map = game.Data.MapObj[mapIndex];
            var hexes = new List<object>();
            for (int y = 0; y < map.HexObj.GetLength(1); y++)
                for (int x = 0; x < map.HexObj.GetLength(0); x++)
                    hexes.Add(Hex(game, map.HexObj[x, y], x, y, mapIndex));
            var terrains = new List<object>();
            for (int i = 0; i <= game.Data.LandscapeTypeCounter && i < game.Data.LandscapeTypeObj.Length; i++)
                if (game.Data.LandscapeTypeObj[i] != null)
                    terrains.Add(Obj("index", i, "name", game.Data.LandscapeTypeObj[i].Name));
            // Names and colours for discovered regimes, including remembered ownership.
            var knownOwners = new HashSet<int>();
            knownOwners.Add(game.Data.Turn);
            foreach (Dictionary<string, object> hex in hexes)
                if ((int)hex["regime"] >= 0) knownOwners.Add((int)hex["regime"]);
            var regimes = new List<object>();
            foreach (int owner in knownOwners)
                if (owner <= game.Data.RegimeCounter)
                {
                    var known = game.Data.RegimeObj[owner];
                    regimes.Add(Obj("index", owner, "name", known.Name, "color", new[] { known.Red, known.Green, known.Blue }));
                }
            int player = game.Data.Turn;
            return NativeWorldDelta.Remember(Obj("type", "snapshot", "protocol", 1, "source", "live", "snapshot_id", ++sequence,
                "game_version", typeof(GameClass).Assembly.GetName().Version.ToString(),
                "round", game.Data.Round, "player_regime", player, "read_only", !Workspace.AllowWrite,
                "context", Workspace.Context(game), "graphics_revision", Workspace.GraphicsRevision,
                "selected_unit", game.EditObj.UnitSelected, "campaign_id", game.Data.GameID.ToString(),
                "camera", new[] { game.CornerX, game.CornerY, game.EditObj.Zoom },
                "map", Obj("index", mapIndex, "name", map.Name, "width", map.HexObj.GetLength(0),
                    "height", map.HexObj.GetLength(1), "wrap_x", map.MapLoop, "coordinates", "odd-q"),
                "terrains", terrains, "regimes", regimes,
                "hexes", hexes, "units", Units(game, mapIndex, -1, -1), "contacts", Contacts(game, mapIndex)));
        }

        private static object Hex(GameClass game, HexClass hex, int x, int y, int mapIndex)
        {
            int player = game.Data.Turn;
            bool visible = !game.Data.ShrowdOn || hex.get_SeeNow(player) > 0;
            int terrain = visible ? hex.LandscapeType : hex.get_LastLT(player);
            string visibility = visible ? "visible" : terrain >= 0 ? "remembered" : "unknown";
            var result = Obj("x", x, "y", y, "visibility", visibility, "terrain", terrain,
                "regime", visible ? hex.Regime : terrain >= 0 ? hex.get_LastReg(player) : -1,
                "sprite", visible ? hex.SpriteNr : terrain >= 0 ? hex.get_LastSpr(player) : -1);
            int logistics = LogisticsValue(game, hex);
            if (logistics >= 0 && terrain >= 0)
            {
                result["logistics"] = logistics;
                result["logistics_overlay"] = LogisticsOverlay.Describe(game, hex, x, y, mapIndex);
            }
            if (visible)
            {
                MapDetails.Add(game, hex, x, y, mapIndex, result);
                result["name"] = hex.Name ?? "";
                result["roads"] = hex.RoadType.Clone();
                result["rivers"] = hex.RiverType.Clone();
                int location = hex.Location;
                if (location >= 0 && location <= game.Data.LocCounter && location < game.Data.LocObj.Length
                    && game.Data.LocObj[location] != null)
                {
                    result["location"] = game.Data.LocObj[location].Name;
                    result["is_city"] = game.Data.LocTypeObj[game.Data.LocObj[location].Type].MaxProd > 0;
                }
            }
            return result;
        }

        internal static int LogisticsMode(GameClass game)
        {
            var edit = game.EditObj;
            if (edit.layerLisAvailable) return 1;
            if (edit.layerLisUsed) return 2;
            if (edit.layerLisTotal) return 3;
            if (edit.layerLisBottlenecks) return 4;
            if (edit.layerLisPreview) return 5;
            return 0;
        }
        internal static int LogisticsValue(GameClass game, HexClass hex)
        {
            int mode = LogisticsMode(game);
            if (mode == 0) return -1;
            int[] values = mode == 1 ? hex.LISpoints : mode == 2 ? hex.LIShistory
                : mode == 3 ? hex.LIStotalHistory : mode == 4 ? hex.LIStotalHistory : hex.tempPreviewLIS;
            if (values == null || values.Length < 7) return -1;
            int value = values[6];
            if (mode == 4) value = Math.Max(0, hex.LIStotalHistory[6] - hex.LIShistory[6]);
            return Math.Max(0, value);
        }
        private static object Contacts(GameClass game, int mapIndex)
        {
            var contacts = new List<object>();
            for (int i = 0; i <= game.Data.UnitCounter; i++)
            {
                var unit = game.Data.UnitObj[i];
                if (unit == null || unit.Regime < 0 || unit.Regime == game.Data.Turn || unit.Map != mapIndex
                    || unit.PreDef != -1 || unit.X < 0 || unit.Y < 0 || unit.OnBoard >= 0) continue;
                if (game.HandyFunctionsObj.CanWeSeeUnit(i, game.Data.Turn) < 1) continue;
                var contact = Obj("x", unit.X, "y", unit.Y, "regime", unit.Regime, "index", i,
                    "identified", unit.Identified, "spotted", unit.Spotted);
                if (unit.Identified)
                {
                    int symbol = -1;
                    if (unit.SFCount >= 0)
                    {
                        int type = game.Data.SFObj[unit.SFList[0]].Type;
                        if (type >= 0) symbol = game.Data.SFTypeObj[type].SymbolSpriteID;
                    }
                    contact["name"] = unit.Name;
                    contact["is_hq"] = unit.IsHQ;
                    contact["sprite_path"] = symbol >= 0 ? BitmapStore.MakeBigString(BitmapStore.GetFileName(symbol)).Replace('\\', '/') : "";
                }
                contacts.Add(contact);
            }
            return contacts;
        }

        private static object Units(GameClass game, int mapIndex, int x, int y)
        {
            var units = new List<object>();
            for (int i = 0; i <= game.Data.UnitCounter && i < game.Data.UnitObj.Length; i++)
            {
                var unit = game.Data.UnitObj[i];
                if (unit == null || unit.Regime != game.Data.Turn || unit.Map != mapIndex || unit.PreDef != -1
                    || unit.X < 0 || unit.Y < 0 || (x >= 0 && (unit.X != x || unit.Y != y))) continue;
                int symbol = -1;
                if (unit.SFCount >= 0)
                {
                    int type = game.Data.SFObj[unit.SFList[0]].Type;
                    if (type >= 0) symbol = game.Data.SFTypeObj[type].SymbolSpriteID;
                }
                string icon = symbol >= 0 ? BitmapStore.MakeBigString(BitmapStore.GetFileName(symbol)).Replace('\\', '/') : "";
                var hex=game.Data.MapObj[mapIndex].HexObj[unit.X,unit.Y];
                int stackOrder=Array.IndexOf(hex.UnitList,i,0,Math.Max(0,hex.UnitCounter+1));
                units.Add(Obj("stack_order",stackOrder,"index", i, "unit_key", MovementOrders.UnitKey(game,i), "name", unit.Name, "regime", unit.Regime, "x", unit.X, "y", unit.Y,
                    "hq", unit.HQ, "guard", unit.cycleOrder < 0, "hq_power", unit.Map == 0 && unit.HQ >= 0 ? (object)game.HandyFunctionsObj.Gethqpow(i) : null,
                    "ammo", unit.StockpileCurrent, "ammo_capacity", game.HandyFunctionsObj.GetMaxStockpile(i), "readiness", game.HandyFunctionsObj.GetAverageRdn(i), "morale", game.HandyFunctionsObj.GetAverageMor(i),
                    "fuel_requested", unit.FuelRequested, "fuel_received", unit.FuelReceived, "supply_requested", unit.SupplyInReq, "supply_received", unit.SupplyIn,
                    "sprite_path", icon, "is_hq", unit.IsHQ, "move_ap_spent", unit.MoveAPSpent,
                    "ap", game.HandyFunctionsObj.GetLowestAp(i)));
            }
            return units;
        }
    }

    internal sealed class BridgeError : Exception
    {
        internal readonly string Code;
        internal BridgeError(string code, string message) : base(message) { Code = code; }
    }
}
