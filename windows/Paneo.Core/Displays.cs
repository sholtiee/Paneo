using System;
using System.Collections.Generic;
using System.Linq;
using System.Security.Cryptography;
using System.Text;

namespace Paneo.Core;

// A logical display can be renamed by Windows. The monitor interface path is
// independent of that name; store only its fingerprint, not the hardware path.
public sealed class MonitorInfo
{
    public readonly string DeviceName, Label;
    public string Id { get; }
    public bool ByNumber => Id == DeviceName;

    public MonitorInfo(string deviceName, string deviceInterface = null, string label = null)
    {
        DeviceName = deviceName;
        Label = label;
        Id = deviceName;
        if (string.IsNullOrWhiteSpace(deviceInterface)) return;
        using var sha = SHA256.Create();
        var bytes = Encoding.UTF8.GetBytes(deviceInterface.Trim().ToUpperInvariant());
        Id = "monitor:" + BitConverter.ToString(sha.ComputeHash(bytes)).Replace("-", "");
    }
}

public sealed class DisplayTopology
{
    public readonly IReadOnlyList<MonitorInfo> Items;
    static readonly StringComparer Match = StringComparer.OrdinalIgnoreCase;

    public DisplayTopology(IEnumerable<MonitorInfo> monitors)
    {
        var snapshot = monitors.ToList();
        var ambiguous = new HashSet<string>(snapshot.GroupBy(m => m.Id, Match)
            .Where(g => g.Count() > 1).Select(g => g.Key), Match);
        Items = snapshot.Select(m => ambiguous.Contains(m.Id)
            ? new MonitorInfo(m.DeviceName, label: m.Label) : m).ToList();
    }

    // Only a legacy number may match DeviceName. A missing monitor fingerprint
    // must never fall back to the device which happens to own its former slot.
    public MonitorInfo Find(string saved) => Items.FirstOrDefault(m =>
        Match.Equals(m.Id, saved) || Match.Equals(m.DeviceName, saved));
    public string Anchor(string saved) => Find(saved)?.Id ?? saved;
    public bool JustConnected(string saved, DisplayTopology previous)
    {
        var match = Find(saved);
        return match != null && previous != null && previous.Find(match.Id) == null;
    }
    public string[] Choices(IEnumerable<string> saved) => Items.Select(m => m.Id)
        .Concat(saved.Where(x => !string.IsNullOrEmpty(x)).Select(Anchor)).Distinct(Match).ToArray();

    public bool SameAs(DisplayTopology previous) => previous != null && Items.Count == previous.Items.Count &&
        Items.All(item =>
        {
            var other = previous.Find(item.DeviceName);
            return other != null && other.Id == item.Id && other.Label == item.Label;
        });

    public void AnchorPlan(DesktopPlan plan)
    {
        if (plan == null) return;
        foreach (var group in plan.Groups)
            group.Displays = group.Displays.Select(Anchor).Distinct(Match).ToList();
    }

    public void Bind(Settings settings)
    {
        AnchorPlan(settings.Desktop);
        AnchorPlan(settings.LastGood);
        AnchorPlan(settings.Previous);
        foreach (var profile in settings.Profiles)
        {
            profile.Monitor = Anchor(profile.Monitor);
            AnchorPlan(profile.Plan);
        }
        foreach (var entry in settings.Layouts.SelectMany(l => l.Items))
            entry.Display = Anchor(entry.Display);
        foreach (var monitor in Items)
            if (!monitor.ByNumber && !string.IsNullOrEmpty(monitor.Label))
                settings.MonitorLabels[monitor.Id] = monitor.Label;
    }
}

public sealed partial class Settings
{
    public Dictionary<string, string> MonitorLabels = new Dictionary<string, string>();
}
