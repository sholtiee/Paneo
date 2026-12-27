using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Newtonsoft.Json.Linq;
using Paneo.Core;

namespace Paneo;

internal sealed class Renderer
{
    readonly string config;
    Process process;
    DateTime lastRead;
    string revision;
    public string State { get; private set; }
    public string Error { get; private set; }
    public Renderer(string file) { config = file; }

    public void Update(object settings, IntPtr preview)
    {
        var exe = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "Paneo.Renderer.exe");
        if (!File.Exists(exe)) throw new FileNotFoundException(exe);
        bool starting = process == null || process.HasExited;
        var status = config + ".status.json";
        if (starting && File.Exists(status)) File.Delete(status);
        lastRead = File.GetLastWriteTimeUtc(status);
        // A fresh revision makes even an unchanged Apply observable to a polling renderer.
        var request = JObject.Parse(Files.Json(settings));
        request["revision"] = revision = Guid.NewGuid().ToString("N");
        Files.Save(config, request);
        State = "loading";
        Error = "";
        if (!starting) return;
        process?.Dispose();
        process = Process.Start(new ProcessStartInfo
        {
            FileName = exe, UseShellExecute = false, CreateNoWindow = true,
            Arguments = "\"" + config + "\" " + Process.GetCurrentProcess().Id + (preview == IntPtr.Zero ? "" : " " + preview.ToInt64()),
            WorkingDirectory = AppDomain.CurrentDomain.BaseDirectory
        });
    }

    public bool Poll()
    {
        if (process == null) return false;
        try
        {
            string path = config + ".status.json";
            var time = File.GetLastWriteTimeUtc(path);
            if (File.Exists(path) && lastRead != time)
            {
                var response = JObject.Parse(File.ReadAllText(path));
                lastRead = time;
                if ((string)response["revision"] != revision) return false;
                State = (string)response["state"];
                Error = (string)response["error"];
                return true;
            }
        }
        catch (IOException) { return false; }
        catch (Newtonsoft.Json.JsonException) { return false; }
        if (!process.HasExited) return false;
        if (State != "error") { State = "error"; Error = "Paneo.Renderer.exe: " + process.ExitCode; }
        process.Dispose(); process = null;
        return true;
    }

    public void Stop()
    {
        if (process == null) return;
        try
        {
            Files.Save(config, new { stop = true, paused = true, groups = Array.Empty<object>() });
            if (!process.WaitForExit(1200)) process.Kill();
        }
        catch (InvalidOperationException) { }
        finally { process.Dispose(); process = null; State = "stopped"; }
    }
}

internal sealed class PreviewSurface : HwndHost
{
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern IntPtr CreateWindowEx(int ex, string cls, string name, int style, int x, int y, int w, int h,
        IntPtr parent, IntPtr menu, IntPtr module, IntPtr extra);
    [DllImport("user32.dll")] static extern bool DestroyWindow(IntPtr window);
    protected override HandleRef BuildWindowCore(HandleRef parent)
    {
        var child = CreateWindowEx(0, "STATIC", "", 0x52000000, 0, 0, 1, 1, parent.Handle, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero);
        if (child == IntPtr.Zero) throw new InvalidOperationException("Preview HWND");
        return new HandleRef(this, child);
    }
    protected override void DestroyWindowCore(HandleRef handle) => DestroyWindow(handle.Handle);
}

internal static class Thumbnails
{
    [StructLayout(LayoutKind.Sequential)] struct Size { public int Width, Height; }
    [ComImport, Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IShellItemImageFactory { void GetImage(Size size, uint flags, out IntPtr bitmap); }
    [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
    static extern void SHCreateItemFromParsingName(string path, IntPtr context, ref Guid iid, [MarshalAs(UnmanagedType.Interface)] out IShellItemImageFactory factory);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr handle);

    public static ImageSource Get(Media item)
    {
        try
        {
            if (item.Type != "video")
            {
                string path = item.Type == "scene" ? Path.Combine(Path.GetDirectoryName(item.Path), "preview.png") : item.Path;
                using var input = File.OpenRead(path);
                var image = new BitmapImage();
                image.BeginInit(); image.StreamSource = input; image.CacheOption = BitmapCacheOption.OnLoad;
                image.DecodePixelWidth = 160; image.EndInit(); image.Freeze();
                return image;
            }
            var iid = typeof(IShellItemImageFactory).GUID;
            SHCreateItemFromParsingName(item.Path, IntPtr.Zero, ref iid, out var factory);
            try
            {
                factory.GetImage(new Size { Width = 160, Height = 96 }, 0, out var bitmap);
                try
                {
                    var image = Imaging.CreateBitmapSourceFromHBitmap(bitmap, IntPtr.Zero, Int32Rect.Empty, BitmapSizeOptions.FromEmptyOptions());
                    image.Freeze(); return image;
                }
                finally { DeleteObject(bitmap); }
            }
            finally { Marshal.ReleaseComObject(factory); }
        }
        catch (Exception) { return null; }
    }
}
