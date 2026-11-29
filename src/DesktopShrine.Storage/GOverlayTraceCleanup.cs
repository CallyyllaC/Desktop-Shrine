namespace DesktopShrine.Storage;

public static class GOverlayTraceCleanup
{
    public static void RemoveObsoleteFiles(
        DesktopShrinePaths paths,
        string? protectedTracePath,
        Action<string> report)
    {
        if (!string.IsNullOrWhiteSpace(protectedTracePath))
        {
            try
            {
                protectedTracePath = paths.ResolveGOverlayCommandTraceFile(protectedTracePath);
            }
            catch (Exception error) when (error is ArgumentException or IOException or NotSupportedException)
            {
                report("Could not resolve configured GOverlay trace; skipping cleanup: " + error.Message);
                return;
            }
        }
        foreach (var directory in new[]
                 {
                     paths.LogsDirectory,
                     Path.Combine(paths.LegacyRoot, "logs"),
                     Path.Combine(paths.LegacyMigrationBackupDirectory, "logs")
                 })
        {
            if (!Directory.Exists(directory))
                continue;

            try
            {
                for (var ancestor = new DirectoryInfo(directory); ancestor is not null; ancestor = ancestor.Parent)
                {
                    if ((ancestor.Attributes & FileAttributes.ReparsePoint) != 0)
                        throw new IOException("Redirected log directories are preserved.");
                }
                foreach (var file in Directory.GetFiles(
                             directory, "goverlay-lcd-command-trace*.log"))
                {
                    if (!string.Equals(Path.GetExtension(file), ".log", StringComparison.OrdinalIgnoreCase)
                        || string.Equals(file, protectedTracePath, StringComparison.OrdinalIgnoreCase))
                        continue;
                    try
                    {
                        File.Delete(file);
                        report("Removed obsolete GOverlay trace: " + file);
                    }
                    catch (Exception error) when (error is IOException or UnauthorizedAccessException)
                    {
                        report("Could not remove obsolete GOverlay trace: " + file + ": " + error.Message);
                    }
                }
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException)
            {
                report("Could not inspect GOverlay trace directory: " + directory + ": " + error.Message);
            }
        }
    }
}
