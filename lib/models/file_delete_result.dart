/// Per-file outcome for batch Move-to-Bin / permanent delete operations.
class FileDeleteResult {
  final List<String> succeeded;
  final List<String> failed;

  const FileDeleteResult({
    this.succeeded = const [],
    this.failed = const [],
  });

  factory FileDeleteResult.allSuccess(List<String> files) =>
      FileDeleteResult(succeeded: List<String>.from(files));

  factory FileDeleteResult.allFailed(List<String> files) =>
      FileDeleteResult(failed: List<String>.from(files));

  /// True only when every requested file was processed successfully.
  bool get success => failed.isEmpty;

  bool get anySucceeded => succeeded.isNotEmpty;
  bool get isPartial => succeeded.isNotEmpty && failed.isNotEmpty;
  bool get hasFailures => failed.isNotEmpty;
  int get total => succeeded.length + failed.length;
}
