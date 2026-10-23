using System;
using System.Collections.Generic;
using System.Reflection;
using HarmonyLib;
using WindowsApplication1;

namespace Segodot.Bridge
{
    // Immutable copies published at the original completed-history boundary. Socket readers never
    // traverse live simulation objects, so reports remain available during synchronous AI work.
    internal static class ReportFeed
    {
        private static readonly object gate = new object();
        private static readonly Queue<object> reports = new Queue<object>();
        private static string epoch = Guid.NewGuid().ToString("N");
        private static int observer = -1, sequence;
        private static object data;
        internal static int Observer { get { lock (gate) return observer; } }
        internal static void Reset()
        {
            lock (gate)
            {
                data = null; observer = -1; sequence = 0; reports.Clear(); epoch = Guid.NewGuid().ToString("N");
            }
        }
        internal static void Observe(GameClass game)
        {
            if (game.AIThreadRunning || game.se1ThreadRunning || game.delegateRunning) return;
            int player = game.Data.Turn;
            if (player < 0 || player > game.Data.RegimeCounter || game.Data.RegimeObj[player] == null || game.Data.RegimeObj[player].AI) return;
            lock (gate)
            {
                if (!ReferenceEquals(data, game.Data) || observer != player)
                {
                    data = game.Data; observer = player; sequence = 0; reports.Clear(); epoch = Guid.NewGuid().ToString("N");
                    var regime = game.Data.RegimeObj[player];
                    var saved = new List<HistoryStepClass>();
                    for (int i = regime.HistoryStepCounter; i >= 0 && saved.Count < 256; i--)
                    {
                        var step = regime.HistoryStep[i];
                        if (IsBattle(step)) saved.Add(step);
                    }
                    saved.Reverse();
                    foreach (var step in saved) Publish(game, step, true);
                }
            }
        }
        private static bool HasBattleSteps(BattleReportClass battle)
        {
            return battle != null && battle.battleStepCounter >= 0 && battle.battleSteps != null
                && battle.battleSteps.Length > 0 && battle.battleSteps[0] != null;
        }
        internal static bool IsBattle(HistoryStepClass step)
        {
            return step != null && (step.LossCounter >= 0 || HasBattleSteps(step.defenderBattleReport));
        }
        internal static void Publish(GameClass game, HistoryStepClass step, bool historical = false)
        {
            var losses = new List<object>();
            for (int i = 0; i <= step.LossCounter; i++)
            {
                int type = step.LossSFType[i];
                bool known = type >= 0 && type <= game.Data.SFTypeCounter;
                int ratio = known ? Math.Max(1, game.Data.SFTypeObj[type].Ratio) : 1;
                losses.Add(GameAdapter.Obj("attacker", step.LossAttacker[i], "type", type,
                    "name", known ? game.Data.SFTypeObj[type].Name : "Unknown troops", "known", known,
                    "dead", known ? step.LossDEAD[i] * ratio : -1,
                    "surviving", known ? step.LossOK[i] * ratio : -1,
                    "start", known ? (step.LossOK[i] + step.LossDEAD[i]) * ratio : -1));
            }
            // The detailed BattleReport contains concealed individuals. The original report
            // window filters each step using 570/571 and 1070/1170 visibility flags. Until that
            // view is ported, publish only the original history panel's already filtered totals.
            lock (gate)
            {
                reports.Enqueue(GameAdapter.Obj("sequence", ++sequence, "round", game.Data.Round,
                    "observer", observer, "map", step.Map, "x", step.X, "y", step.Y,
                    "summary", step.InfoString ?? "", "winner", step.LossRegimeWin,
                    "attacker", step.LossAttReg, "defender", step.LossDefReg,
                    "attacker_name", RegimeName(game, step.LossAttReg), "defender_name", RegimeName(game, step.LossDefReg),
                    "winner_name", RegimeName(game, step.LossRegimeWin),
                    "losses", losses, "historical", historical, "detail_available", false));
                while (reports.Count > 256) reports.Dequeue();
            }
        }
        private static string RegimeName(GameClass game, int regime)
        {
            return regime >= 0 && regime <= game.Data.RegimeCounter ? game.Data.RegimeObj[regime].Name : "Unknown";
        }
        internal static object Query(Dictionary<string, object> request)
        {
            int after = GameAdapter.Argument(request, "after", 0);
            string expected = request.ContainsKey("epoch") ? Convert.ToString(request["epoch"]) : "";
            lock (gate)
            {
                var result = new List<object>();
                foreach (Dictionary<string, object> report in reports)
                    if (expected != epoch || (int)report["sequence"] > after) result.Add(report);
                return GameAdapter.Obj("epoch", epoch, "observer", observer, "latest", sequence,
                    "reports", result, "retained_limit", 256, "oldest", Math.Max(1, sequence - reports.Count + 1));
            }
        }
    }

    [HarmonyPatch]
    internal static class HistoryReportPatch
    {
        static bool Prepare() { return GameLoopPatch.CompatibleBuild(); }
        static MethodBase TargetMethod() { return AccessTools.Method(typeof(HandyFunctionsclass), "HistoryAddHex"); }
        static void Prefix(int histyp, out int __state)
        {
            int observer = ReportFeed.Observer; var game = DrawMod.TGame;
            __state = histyp == 4 && game != null && observer >= 0 && observer <= game.Data.RegimeCounter
                ? game.Data.RegimeObj[observer].HistoryStepCounter : Int32.MaxValue;
        }
        static void Postfix(int histyp, int __state)
        {
            if (histyp != 4 || __state == Int32.MaxValue) return;
            try
            {
                var game = DrawMod.TGame; int observer = ReportFeed.Observer;
                var regime = game.Data.RegimeObj[observer];
                // Only entries the original FOW/recon filter actually added for this observer.
                for (int i = __state + 1; i <= regime.HistoryStepCounter; i++)
                    if (ReportFeed.IsBattle(regime.HistoryStep[i])) ReportFeed.Publish(game, regime.HistoryStep[i]);
            }
            catch (Exception error) { Transport.Log("Could not publish completed battle report: " + error.Message); }
        }
    }
}
