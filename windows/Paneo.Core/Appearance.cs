using System;
using System.Collections.Generic;
using System.Linq;

namespace Paneo.Core;

// A null value means that the DWORD did not exist before the change.
public sealed class AppearanceChange
{
    public string Key;
    public string Previous;
    public string Applied;
    public string BeforeTest;
    public bool Pending;
    public bool New;
}

public interface IAppearance
{
    string Read(string key);
    void Write(string key, string value);
}

public sealed class ChangeLog
{
    public List<AppearanceChange> Changes = new List<AppearanceChange>();
    public bool Testing => Changes.Any(c => c.Pending);

    // Check ownership again on each write, including recovery after a crash.
    public void Apply(IAppearance system, string key, string desired, Action persist)
    {
        string now = system.Read(key);
        if (now == desired) return;
        var change = Changes.SingleOrDefault(c => c.Key == key);
        if (change != null && (change.Pending || change.Applied != now)) throw new InvalidOperationException(key);
        if (change == null)
        {
            change = new AppearanceChange { Key = key, Previous = now, New = true };
            Changes.Add(change);
        }
        change.BeforeTest = now;
        change.Pending = true;
        change.Applied = desired;
        persist();
        system.Write(key, desired);
        if (system.Read(key) != desired) throw new InvalidOperationException(key);
    }

    public void Confirm(Action persist)
    {
        foreach (var c in Changes) { c.New = c.Pending = false; c.BeforeTest = null; }
        persist();
    }

    public List<string> Restore(IAppearance system, bool pendingOnly, Action persist)
    {
        var problems = new List<string>();
        foreach (var c in Changes.ToArray().Reverse())
        {
            if (pendingOnly && !c.Pending) continue;
            try
            {
                var current = system.Read(c.Key);
                var target = pendingOnly ? c.BeforeTest : c.Previous;
                if (current == c.Applied)
                {
                    system.Write(c.Key, target);
                    if (system.Read(c.Key) != target) throw new InvalidOperationException(c.Key);
                }
                else if (current != target)
                {
                    // External change: relinquish ownership without overwriting it.
                    problems.Add(c.Key);
                    Changes.Remove(c);
                    continue;
                }
                if (!pendingOnly || c.New) Changes.Remove(c);
                else { c.Applied = target; c.Pending = false; c.BeforeTest = null; }
            }
            catch (Exception ex) { problems.Add(c.Key + ": " + ex.Message); }
        }
        persist();
        return problems;
    }
}

public sealed partial class Settings
{
    public bool ExperimentalAppearance;
}
