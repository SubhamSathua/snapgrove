import 'package:flutter/material.dart';

const String kQueueFolderName = 'Queue';
const String kLegacyQueueFolderName = '_queue';
const String kQueueDisplayName = 'Queue';
const Color kQueueFolderColor = Color(0xFF14B8A6); // Teal

bool isQueueFolderName(String name) {
  final lower = name.trim().toLowerCase();
  return lower == 'queue' || lower == '_queue';
}

String displayFolderName(String name) =>
    isQueueFolderName(name) ? kQueueDisplayName : name;

/// Returns the existing on-disk Queue folder name if `_queue` or `Queue` already
/// exists in [existingFolders], defaulting to [kQueueFolderName] (`'Queue'`).
String resolveExistingQueueFolderName(Iterable<String> existingFolders) {
  for (final folder in existingFolders) {
    if (folder.trim().toLowerCase() == 'queue') return folder;
  }
  for (final folder in existingFolders) {
    if (folder.trim().toLowerCase() == '_queue') return folder;
  }
  return kQueueFolderName;
}

/// Moves the Queue folder (if present) to index 0 while preserving the
/// relative order of all other items.
void pinQueueFirst<T>(List<T> items, String Function(T) getName) {
  final idx = items.indexWhere((item) => isQueueFolderName(getName(item)));
  if (idx > 0) {
    final queueItem = items.removeAt(idx);
    items.insert(0, queueItem);
  }
}
