// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors

using Meltype.Keyboard;
using Meltype.WindowsIme;
using ImeMode = Meltype.WindowsIme.ImeMode;

namespace Meltype.Tests;

// Fork-only verification: native focus integration is separated from simulated IME query/write results.
internal static class ImeAutoCloseTests
{
    private static ImeTarget Target(int focus = 2) => new(new IntPtr(1), new IntPtr(focus), 3, 4);

    [Test]
    public static void ImeAutoClose_RejectsStaleDisabledOrChangedTargetWithoutConsumingAttempt()
    {
        var original = Target();
        foreach (var scenario in new[] { "stale", "disabled", "disabled-late", "focus", "window", "thread", "process", "missing", "unknown", "closed", "limit" })
        {
            var count = scenario == "limit" ? 3 : 1;
            var last = 1000L;
            var oldCount = count;
            var writes = 0;
            var reads = 0;
            ImeTarget? current = scenario switch
            {
                "focus" => Target(5),
                "window" => original with { TopLevel = new IntPtr(6) },
                "thread" => original with { ThreadId = 8 },
                "process" => original with { ProcessId = 9 },
                "missing" => null,
                _ => original with { }
            };
            var mode = scenario == "unknown" ? ImeMode.Unknown : scenario == "closed" ? ImeMode.Closed : ImeMode.Open;
            var result = KeyboardFront.TryAutoCloseSystemIme(mode, original,
                () => { reads++; return scenario != "disabled" && (scenario != "disabled-late" || reads == 1); },
                () => scenario == "stale", () => current, 1100, ref count, ref last,
                _ => { writes++; return true; });
            Assert.True(result is null, scenario + ": no attempt");
            Assert.Equal(0, writes, scenario + ": no IME write");
            Assert.Equal(oldCount, count, scenario + ": no attempt consumed");
            Assert.Equal(1000L, last, scenario + ": timestamp unchanged");
        }
    }

    [Test]
    public static void ImeAutoClose_UnchangedTargetClosesOnceAndCountsActualAttempts()
    {
        var original = Target();
        var count = 1;
        var last = 1000L;
        var writes = 0;
        foreach (var succeeds in new[] { true, false })
        {
            var result = KeyboardFront.TryAutoCloseSystemIme(ImeMode.Open, original,
                () => true, () => false, () => original with { }, 1200 + writes, ref count, ref last,
                t => { Assert.Equal(original, t); writes++; return succeeds; });
            Assert.True(result == succeeds, "actual result is returned");
            Assert.Equal(1 + writes, count, "exactly one attempt per write");
            Assert.Equal(1199L + writes, last);
        }
        Assert.Equal(2, writes);
        Assert.Equal(3, count);
        var expired = KeyboardFront.TryAutoCloseSystemIme(ImeMode.Open, original, () => true, () => false,
            () => original, 12000, ref count, ref last, _ => true);
        Assert.True(expired == true, "limit resets after inactivity");
        Assert.Equal(1, count);
    }

    [Test]
    public static void ImeAutoClose_RealWin32FocusChangeAfterQuery()
    {
        using var form = new Form { Text = "Meltype IME guard test", Width = 340, Height = 180 };
        using var a = new TextBox { Left = 10, Top = 10, Width = 180 };
        using var b = new TextBox { Left = 10, Top = 50, Width = 180 };
        form.Controls.AddRange([a, b]);
        form.Show();
        form.Activate();

        ImeTarget Focus(Control control)
        {
            Assert.True(control.Focus(), "WinForms focus succeeds");
            Application.DoEvents();
            var target = ImeTarget.FromForeground();
            Assert.True(target is not null && target.Focus == control.Handle &&
                target.TopLevel == form.Handle, "actual Win32 foreground and focused HWND match the test field");
            return target!;
        }

        var count = 0;
        var last = 0L;
        var writes = 0;
        for (var i = 0; i < 10; i++)
        {
            var before = Focus(a);
            // Simulate a delayed successful IME query: the UI moves before its reply is consumed.
            var after = Focus(b);
            Assert.True(before != after, "Win32 confirms different input targets");
            var skipped = KeyboardFront.TryAutoCloseSystemIme(ImeMode.Open, before, () => true, () => false,
                ImeTarget.FromForeground, 1000, ref count, ref last, _ => { writes++; return true; });
            Assert.True(skipped is null, "old input target must not be closed");
            Assert.Equal(0, writes);
            Assert.Equal(0, count);
            Assert.Equal(0L, last);
        }

        var stable = Focus(a);
        var closed = KeyboardFront.TryAutoCloseSystemIme(ImeMode.Open, stable, () => true, () => false,
            ImeTarget.FromForeground, 1000, ref count, ref last,
            t => { Assert.Equal(stable, t); writes++; return true; });
        Assert.True(closed == true, "stable Win32 focus permits the close");
        Assert.Equal(1, writes);
        Assert.Equal(1, count);
    }
}
