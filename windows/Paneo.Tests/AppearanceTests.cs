using System;
using System.Collections.Generic;
using Paneo.Core;

partial class Tests
{
    sealed class FakeShell : IAppearance
    {
        internal readonly Dictionary<string, string> Fields = new Dictionary<string, string>();
        internal Action BeforeWrite;
        public string Read(string key) => Fields.TryGetValue(key, out string value) ? value : null;
        public void Write(string key, string value)
        {
            BeforeWrite?.Invoke();
            if (value == null) Fields.Remove(key);
            else Fields[key] = value;
        }
    }

    static partial void Personalization()
    {
        var shell = new FakeShell();
        var log = new ChangeLog();
        string disk = "";
        void Save() => disk = Files.Json(log);
        shell.BeforeWrite = () => Check(Files.Parse<ChangeLog>(disk).Testing, "Persist before write");
        log.Apply(shell, "icons", "1", Save);
        shell.BeforeWrite = null;
        log = Files.Parse<ChangeLog>(disk);
        log.Restore(shell, true, Save);
        Check(!shell.Fields.ContainsKey("icons"), "Crash recovery removes newly created setting");
        shell.Write("size", "32");
        log.Apply(shell, "size", "48", Save);
        log.Confirm(Save);
        log.Apply(shell, "size", "64", Save);
        log.Restore(shell, true, Save);
        Check(shell.Read("size") == "48", "Preview rollback restores last confirmed value");
        log.Restore(shell, false, Save);
        Check(shell.Read("size") == "32", "Full rollback restores original value");
        log.Apply(shell, "size", "72", Save);
        shell.Write("size", "36");
        Check(log.Restore(shell, false, Save).Count == 1 && shell.Read("size") == "36", "Honor external edits");
    }
}
