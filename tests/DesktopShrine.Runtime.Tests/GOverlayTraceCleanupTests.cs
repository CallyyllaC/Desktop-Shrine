using DesktopShrine.Storage;
using DesktopShrine.Runtime;
using Microsoft.Extensions.Logging.Abstractions;
using System.Diagnostics;
using Xunit;

namespace DesktopShrine.Runtime.Tests;

public sealed class GOverlayTraceCleanupTests : IDisposable
{
    private readonly string root = Path.Combine(
        Path.GetTempPath(), "DesktopShrineTraceCleanupTests", Guid.NewGuid().ToString("N"));

    [Fact]
    public void RemovesOnlyOldTraceFilesFromKnownLogDirectories()
    {
        var paths = new DesktopShrinePaths(root);
        var directories = new[]
        {
            paths.LogsDirectory,
            Path.Combine(paths.LegacyRoot, "logs"),
            Path.Combine(paths.LegacyMigrationBackupDirectory, "logs")
        };
        foreach (var directory in directories)
        {
            Directory.CreateDirectory(directory);
            File.WriteAllText(Path.Combine(directory, "goverlay-lcd-command-trace.log"), "old");
            File.WriteAllText(Path.Combine(directory, "goverlay-lcd-command-trace TN.log"), "old copy");
            File.WriteAllText(Path.Combine(directory, "other.log"), "keep");
            File.WriteAllText(Path.Combine(directory, "goverlay-lcd-command-trace.logbook"), "keep");
        }
        Directory.CreateDirectory(paths.PluginConfigurationDirectory);
        var configuration = Path.Combine(paths.PluginConfigurationDirectory, "goverlay.json");
        File.WriteAllText(configuration, "{}");
        var messages = new List<string>();

        GOverlayTraceCleanup.RemoveObsoleteFiles(paths, null, messages.Add);
        GOverlayTraceCleanup.RemoveObsoleteFiles(paths, null, messages.Add);

        Assert.Equal(6, messages.Count);
        Assert.True(File.Exists(configuration));
        foreach (var directory in directories)
        {
            Assert.True(File.Exists(Path.Combine(directory, "other.log")));
            Assert.True(File.Exists(Path.Combine(directory, "goverlay-lcd-command-trace.logbook")));
            Assert.Equal(2, Directory.GetFiles(directory).Length);
        }
    }

    [Theory]
    [InlineData("canonical")]
    [InlineData("legacy")]
    [InlineData("backup")]
    public void CleanupAndMigrationPreserveTracesUnderAJunctionAncestor(string location)
    {
        var paths = new DesktopShrinePaths(root);
        var junction = location switch
        {
            "canonical" => paths.Root,
            "legacy" => paths.LegacyRoot,
            _ => paths.LegacyMigrationBackupDirectory
        };
        Directory.CreateDirectory(Path.GetDirectoryName(junction)!);
        if (location != "legacy")
        {
            Directory.CreateDirectory(paths.LegacyRoot);
            File.WriteAllText(Path.Combine(paths.LegacyRoot, "configuration.json"), "legacy settings");
        }
        var target = Path.Combine(root, "redirected-target");
        Directory.CreateDirectory(Path.Combine(target, "logs"));
        var trace = Path.Combine(target, "logs", DesktopShrinePaths.GOverlayTraceFileName);
        File.WriteAllText(trace, "outside redirected log tree");
        using var process = Process.Start(new ProcessStartInfo("cmd.exe")
        {
            Arguments = $"/c mklink /J \"{junction}\" \"{target}\"",
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true
        })!;
        process.WaitForExit();
        Assert.Equal(0, process.ExitCode);
        try
        {
            var messages = new List<string>();
            GOverlayTraceCleanup.RemoveObsoleteFiles(paths, null, messages.Add);
            new LocalAppDataMigration(NullLogger<LocalAppDataMigration>.Instance).Migrate(paths);
            Assert.True(File.Exists(trace));
            Assert.Contains(messages, message => message.Contains("Redirected", StringComparison.Ordinal));
        }
        finally
        {
            // Delete the junction itself, without traversing its target.
            Directory.Delete(junction);
        }
    }

    [Fact]
    public void ConfiguredLegacyTraceSurvivesCleanupAndMigrationAcrossRestarts()
    {
        var paths = new DesktopShrinePaths(root);
        var legacyLogs = Path.Combine(paths.LegacyRoot, "logs");
        Directory.CreateDirectory(legacyLogs);
        var active = Path.Combine(legacyLogs, DesktopShrinePaths.GOverlayTraceFileName);
        File.WriteAllText(active, "keep diagnostics");
        var migration = new LocalAppDataMigration(NullLogger<LocalAppDataMigration>.Instance);

        for (var launch = 0; launch < 2; launch++)
        {
            GOverlayTraceCleanup.RemoveObsoleteFiles(paths, active, _ => { });
            migration.Migrate(paths, active);
        }

        Assert.Equal("keep diagnostics", File.ReadAllText(active));
        Assert.False(File.Exists(paths.GOverlayCommandTraceFile));
    }

    [Fact]
    public void PreservesAnExplicitlyConfiguredTraceAndContinuesPastLockedFiles()
    {
        var paths = new DesktopShrinePaths(root);
        Directory.CreateDirectory(paths.LogsDirectory);
        var protectedPath = paths.GOverlayCommandTraceFile;
        var lockedPath = Path.Combine(paths.LogsDirectory, "goverlay-lcd-command-trace locked.log");
        var oldPath = Path.Combine(paths.LogsDirectory, "goverlay-lcd-command-trace old.log");
        File.WriteAllText(protectedPath, "keep active diagnostics");
        File.WriteAllText(oldPath, "remove");
        var messages = new List<string>();
        using (File.Open(lockedPath, FileMode.Create, FileAccess.Write, FileShare.None))
        {
            GOverlayTraceCleanup.RemoveObsoleteFiles(paths, protectedPath, messages.Add);
            Assert.True(File.Exists(lockedPath));
            Assert.True(File.Exists(protectedPath));
            Assert.False(File.Exists(oldPath));
            Assert.Contains(messages, message => message.Contains("Could not remove", StringComparison.Ordinal));
        }
        GOverlayTraceCleanup.RemoveObsoleteFiles(paths, protectedPath, messages.Add);
        Assert.False(File.Exists(lockedPath));
        Assert.Equal("keep active diagnostics", File.ReadAllText(protectedPath));
    }

    public void Dispose()
    {
        if (Directory.Exists(root))
            Directory.Delete(root, recursive: true);
    }
}
