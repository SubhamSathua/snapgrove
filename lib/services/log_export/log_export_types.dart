/// Result kinds for [LogExportService.export].
enum LogExportStatus {
  /// A real file was written to a user-chosen location (desktop save dialog).
  saved,

  /// The system share sheet was opened and the file was handed off (mobile).
  shared,

  /// Text was copied to the clipboard instead of shared (web).
  copied,

  /// The user dismissed the save/share UI; nothing was exported.
  cancelled,

  /// Export failed; [LogExportResult.message] holds the reason.
  failed,
}

/// Outcome of a log export attempt.
class LogExportResult {
  final LogExportStatus status;

  /// Path the file was saved to, when [status] is [LogExportStatus.saved].
  final String? location;

  /// Failure reason, when [status] is [LogExportStatus.failed].
  final String? message;

  const LogExportResult(this.status, {this.location, this.message});
}
