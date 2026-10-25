using System;
using System.Drawing;
using WindowsApplication1;

namespace Segodot.Bridge
{
    internal static class NativeCanvas
    {
        internal static void Resize(GameClass game, Form1 form, int width, int height)
        {
            var old = form.Screeny;
            bool menu = old is FirstScreenClass2;
            int view = game.EditObj.SetViewMode2;
            int frontendCategory = -1;
            WindowClass document = null;
            foreach (var window in Workspace.Windows(form))
            {
                if (window is TabPrefsWindowClass2) frontendCategory = Convert.ToInt32(NativeUi.Field(window, "currentCat"));
                if (!(window is TabManagementWindowClass2)) continue;
                foreach (var part in window.SubPartList)
                    if (part is UDSPartClass) { document = window; break; }
            }
            // A management constructor reruns the page's script. Keep the live window,
            // resolved controls and unsent slider values when rebuilding the HUD around it.
            if (document != null)
            {
                var windows = Workspace.Windows(form);
                for (int i = 0; i < windows.Length; i++)
                    if (ReferenceEquals(windows[i], document))
                        windows[i] = new WindowClass(ref game, 1, 1, 0);
            }
            old.Dispose();
            game.ScreenWidth = game.RealScreenWidth = width;
            game.ScreenHeight = game.RealScreenHeight = height;
            form.doubleSize = false;
            form.doubleModX = form.doubleModY = 1;
            if (!LibraryRuntime.Enabled) form.ClientSize = new Size(width, height);
            if (document != null) game.EditObj.SetViewMode2 = 0;
            try
            {
                form.Screeny = menu ? (ScreenClass)new FirstScreenClass2(ref game, form, true)
                    : new PlayScreenClass2(ref game, form);
            }
            finally { game.EditObj.SetViewMode2 = view; }
            if (frontendCategory >= 0)
                foreach (var window in Workspace.Windows(form))
                    if (window is TabPrefsWindowClass2)
                    { NativeUi.SetField(window, "currentCat", frontendCategory); window.DoRefresh(); }
            if (document != null)
            {
                var rect = DrawMod.GetRectForTab(view);
                int w = document.OwnBitmap.Width, h = document.OwnBitmap.Height;
                // Keep this document's original viewport and scroll geometry until closed.
                // New documents use the newly sized canvas immediately.
                rect.X = Math.Max(0, Math.Min(rect.X, width - w));
                rect.Y = Math.Max(0, Math.Min(rect.Y, height - h));
                foreach (var window in Workspace.Windows(form))
                    if (window is MapWindowClass2) document.LowerWindow = window;
                document.LowerRect = new Rectangle(rect.X, rect.Y, w, h);
                int id = form.Screeny.AddWindow(document, rect.X, rect.Y, w, h, document.LowerRect);
                NativeUi.SetField(form.Screeny, "WTabs", id);
                // Refresh the resource tabs now that the original view mode is restored.
                foreach (var window in Workspace.Windows(form))
                    if (window is ResourceWindowClass2) window.DoRefresh();
            }
            form.Screeny.FlagAll();
            form.PaintScreeny();
        }
    }
}
