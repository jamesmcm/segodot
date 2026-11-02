using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text.RegularExpressions;
using WindowsApplication1;

namespace Segodot.Bridge
{
    // Player-owned management facts from the same SE_Data tables as the original
    // screens. Never expose complete tables: several mix every regime's data.
    internal sealed class ManagementCatalog
    {
        private readonly GameClass game;
        private readonly int owner;
        private readonly List<object> entries = new List<object>();
        private readonly List<string> unavailable = new List<string>();
        private readonly Dictionary<int, Table> tables = new Dictionary<int, Table>();

        private ManagementCatalog(GameClass game)
        {
            this.game = game;
            owner = game.Data.RegimeObj[game.Data.Turn].id;
        }

        internal static object Get(GameClass game, Form1 form, Dictionary<string, object> request)
        {
            if (!GameAdapter.Ready(game, form) || NativeDialogs.HasActive)
                throw new BridgeError("not_ready", "Management data requires an idle human turn.");
            if (Workspace.Text(request, "context") != Workspace.Context(game))
                throw new BridgeError("stale_context", "Refresh management data for the current turn.");
            var catalog = new ManagementCatalog(game);
            catalog.Zones();
            catalog.Leaders();
            catalog.Models();
            catalog.Research();
            catalog.Councils();
            catalog.Cards();
            return GameAdapter.Obj("context", Workspace.Context(game), "graphics_revision", Workspace.GraphicsRevision,
                "round", game.Data.Round, "player_regime", game.Data.Turn, "entries", catalog.entries,
                "unavailable", catalog.unavailable);
        }

        private Table Read(int id)
        {
            Table table;
            if (tables.TryGetValue(id, out table)) return table;
            int slot = game.HandyFunctionsObj.GetStringListByID(game.EventRelatedObj.CheckStringlistID("SE_Data", id, 0, 0));
            table = new Table(slot >= 0 && slot <= game.Data.StringListCounter ? game.Data.StringListObj[slot] : null);
            tables.Add(id, table);
            if (!table.Available) unavailable.Add("SE_Data " + id);
            return table;
        }

        private Dictionary<string, object> Add(string kind, int id, string name, string summary, string description, Dictionary<string, object> facts)
        {
            var entry = GameAdapter.Obj("kind", kind, "id", id, "name", String.IsNullOrWhiteSpace(name) ? kind + " #" + id : name, "summary", summary,
                "description", Clean(description), "facts", facts, "links", new List<object>());
            entries.Add(entry);
            return entry;
        }

        private static void Link(Dictionary<string, object> entry, string kind, int id, string label)
        {
            if (id >= 0) ((List<object>)entry["links"]).Add(GameAdapter.Obj("kind", kind, "id", id, "label", label));
        }

        private void Position(Dictionary<string, object> entry, int x, int y)
        {
            var map = game.Data.MapObj[0];
            if (x < 0 || y < 0 || x > map.MapWidth || y > map.MapHeight) return;
            var hex = map.HexObj[x, y];
            if (game.Data.ShrowdOn && hex.get_SeeNow(game.Data.Turn) < 1 && hex.get_LastLT(game.Data.Turn) < 0) return;
            entry["hex"] = new[] { x, y };
            entry["map"] = 0;
        }

        private static string Clean(string text)
        {
            // Inline original tooltips contain executable formula payloads. Keep
            // their human label; the original report owns interactive formula UI.
            return Regex.Replace(text ?? "", @"<<([^<>]*)>>", match => {
                string[] parts = match.Groups[1].Value.Split(';');
                return parts.Length > 1 ? parts[1] : parts[0];
            });
        }

        private void Zones()
        {
            var zones = Read(123); var keys = Read(160); var assets = Read(148); var types = Read(144); var logs = Read(241);
            var labels = new Dictionary<string, string> {
                {"pop", "Population points"}, {"worker", "Worker points"}, {"popHapiness", "Population happiness"},
                {"workerHapiness", "Worker happiness"}, {"administrativeStrain", "Administrative strain"},
                {"popHunger", "Population hunger"}, {"workerHunger", "Worker hunger"}, {"popLoyalty", "Population loyalty"}
            };
            for (int z = 0; z <= zones.Last; z++)
            {
                if (zones.Int(z, 8) != owner) continue;
                int id = zones.Int(z, 0);
                var facts = new Dictionary<string, object>();
                for (int k = 0; k <= keys.Last; k++)
                    if (keys.Int(k, 0) == id && labels.ContainsKey(keys.Text(k, 1))) facts[labels[keys.Text(k, 1)]] = keys.Number(k, 2);
                var entry = Add("zone", id, zones.Text(z, 7), "Zone", zones.Text(z, 14), facts);
                Position(entry, zones.Int(z, 10), zones.Int(z, 11));
                int count = 0, construction = 0;
                for (int a = 0; a <= assets.Last; a++)
                {
                    if (assets.Int(a, 0) != id) continue;
                    int type = types.Row(assets.Int(a, 1));
                    bool building = assets.Int(a, 8, 0) > 0;
                    var assetFacts = GameAdapter.Obj("Level", assets.Number(a, 2), "Production modifier (%)", assets.Number(a, 11),
                        "Upkeep paid last (%)", assets.Number(a, 13), "Construction rounds", assets.Number(a, 7));
                    if (type >= 0) assetFacts["Ownership"] = types.Int(type, 5, 0) > 0 ? "Public" : "Private";
                    var asset = Add("asset", assets.Int(a, 9), String.IsNullOrWhiteSpace(assets.Text(a, 10)) ? types.Text(type, 1) : assets.Text(a, 10),
                        zones.Text(z, 7) + " · " + types.Text(type, 1) + (building ? " · Under construction" : ""),
                        types.Text(type, 30), assetFacts);
                    asset["under_construction"] = building;
                    var trace = new List<string>();
                    for (int l = 0; l <= logs.Last; l++)
                        if (logs.Int(l, 0) == assets.Int(a, 9) && !String.IsNullOrWhiteSpace(logs.Text(l, 2))) trace.Add(Clean(logs.Text(l, 2)));
                    asset["log"] = trace;
                    Position(asset, assets.Int(a, 3), assets.Int(a, 4));
                    Link(asset, "zone", id, zones.Text(z, 7));
                    count++; if (building) construction++;
                }
                facts["Assets"] = count; facts["Assets under construction"] = construction;
            }
        }

        private void Leaders()
        {
            var leaders = Read(196); var skills = Read(199); var skillTypes = Read(203);
            for (int r = 0; r <= leaders.Last; r++)
            {
                int job = leaders.Int(r, 6), id = leaders.Int(r, 0), target = leaders.Int(r, 7);
                if (leaders.Int(r, 5) != owner || job < 1 || job > 11) continue;
                var facts = GameAdapter.Obj("Relation", leaders.Number(r, 20), "Loyalty", leaders.Number(r, 19),
                    "Capability level", leaders.Int(r, 1, 0) > 0 ? leaders.Number(r, 1) : null);
                var entry = Add("leader", id, game.EventRelatedObj.Helper_GetCharacterName(id),
                    game.EventRelatedObj.Helper_GetCharacterJobTitle(id), "Skill values are learned skill, before task modifiers.", facts);
                for (int s = 0; s <= skills.Last; s++)
                    if (skills.Int(s, 0) == id)
                    {
                        string name = skillTypes.Text(skillTypes.Row(skills.Int(s, 1)), 1);
                        if (!String.IsNullOrWhiteSpace(name)) facts["Skill · " + name] = skills.Number(s, 2);
                    }
                if (job == 10) Link(entry, "zone", target, "Governed zone");
                if (job == 5 || job == 9) Link(entry, "council", target, "Council");
                if (job == 3 || job == 4)
                    for (int u = 0; u <= game.Data.UnitCounter; u++)
                    {
                        var unit = game.Data.UnitObj[u];
                        if (unit == null || unit.Regime != game.Data.Turn || unit.PreDef != -1 || unit.Historical < 0) continue;
                        if (game.Data.HistoricalUnitObj[unit.Historical].ID == target)
                            Link(entry, "unit", u, unit.Name);
                    }
            }
        }

        private void Models()
        {
            var models = Read(228); var types = Read(225); var stats = Read(348);
            for (int r = 0; r <= models.Last; r++)
            {
                if (models.Int(r, 2) != owner) continue;
                int modelId = models.Int(r, 0), typeId = models.Int(r, 1), type = types.Row(typeId);
                // Discovered types have no model ID yet. Give them a separate,
                // deterministic catalog identity rather than merging all -1 rows.
                int id = modelId >= 0 ? modelId : -typeId - 1;
                var facts = GameAdapter.Obj("Version", models.Number(r, 4), "BP invested", models.Number(r, 7), "BP needed", models.Number(r, 8));
                int sf = game.HandyFunctionsObj.GetSFTypeByID(models.Int(r, 5));
                if (sf >= 0 && sf <= game.Data.SFTypeCounter)
                {
                    var values = game.Data.SFTypeObj[sf].SFTypeVar;
                    for (int s = 0; s <= stats.Last; s++)
                    {
                        int stat = stats.Int(s, 0);
                        if (stats.Int(s, 3, 0) > 0 || stats.Int(s, 4, 0) > 0 || stat < 0 || values == null || stat >= values.Length) continue;
                        string name = stats.Text(s, 1);
                        if (values[stat] > 0 && !String.IsNullOrWhiteSpace(name)) facts[name] = values[stat];
                    }
                }
                Add("model", id, String.IsNullOrWhiteSpace(models.Text(r, 3)) ? types.Text(type, 1) + " (not designed)" : models.Text(r, 3), types.Text(type, 1),
                    "Positive operational stats exposed by the original model comparison. Design rolls and hidden stats are excluded.", facts);
            }
        }

        private void Research()
        {
            var known = Read(187); var types = Read(190);
            for (int r = 0; r <= known.Last; r++)
            {
                if (known.Int(r, 1) != owner) continue;
                int id = known.Int(r, 0), t = types.Row(id);
                double? progress = known.Number(r, 2);
                Add("research", id, types.Text(t, 1), progress >= 100 ? "Completed" : "Discovered · " + progress + "%",
                    types.Text(t, 9), GameAdapter.Obj("Progress (%)", progress));
            }
        }

        private void Councils()
        {
            var councils = Read(184); var types = Read(188); var tasks = Read(185); var taskTypes = Read(189);
            for (int r = 0; r <= councils.Last; r++)
            {
                if (councils.Int(r, 2) != owner) continue;
                int id = councils.Int(r, 0);
                var facts = GameAdapter.Obj("Requested budget (%)", councils.Number(r, 3), "Assigned BP", councils.Number(r, 4), "Received BP", councils.Number(r, 5));
                for (int t = 0; t <= tasks.Last; t++)
                    if (tasks.Int(t, 0) == id)
                    {
                        string name = taskTypes.Text(taskTypes.Row(tasks.Int(t, 1)), 1);
                        facts[name + " · budget (%)"] = tasks.Number(t, 2);
                        facts[name + " · assigned BP"] = tasks.Number(t, 3);
                    }
                Add("council", id, types.Text(types.Row(councils.Int(r, 1)), 1), "Council budget and tasks", "Current original allocations; change them in original management.", facts);
            }
        }

        private void Cards()
        {
            var regime = game.Data.RegimeObj[game.Data.Turn];
            for (int i = 0; i <= regime.ActionCardCounter; i++)
            {
                int slot = regime.ActionCard[i];
                if (slot < 0 || slot > game.Data.ActionCardCounter || game.Data.ActionCardObj[slot] == null) continue;
                var card = game.Data.ActionCardObj[slot];
                Add("card", i, card.Title, "Stratagem in hand", card.Text + "\n" + card.MouseOver,
                    GameAdapter.Obj("Base PP cost", card.PPCost));
            }
        }

        // Nullable numeric access distinguishes absent values from measured zero.
        private sealed class Table
        {
            private readonly StringListClass data;
            internal Table(StringListClass data) { this.data = data; }
            internal bool Available { get { return data != null; } }
            internal int Last { get { return data == null ? -1 : data.Length; } }
            internal string Text(int row, int col)
            {
                return data != null && row >= 0 && row <= data.Length && col >= 0 && col <= data.Width ? data.Data[row, col] ?? "" : "";
            }
            internal double? Number(int row, int col)
            {
                double value;
                return Double.TryParse(Text(row, col), NumberStyles.Float, CultureInfo.InvariantCulture, out value) && !Double.IsNaN(value) && !Double.IsInfinity(value) ? (double?)value : null;
            }
            internal int Int(int row, int col, int fallback = -1)
            {
                double? value = Number(row, col);
                return value.HasValue && value >= Int32.MinValue && value <= Int32.MaxValue ? (int)Math.Round(value.Value) : fallback;
            }
            internal int Row(int id)
            {
                if (id < 0) return -1;
                for (int r = 0; r <= Last; r++) if (Int(r, 0) == id) return r;
                return -1;
            }
        }
    }
}
