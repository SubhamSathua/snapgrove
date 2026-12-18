import 'package:flutter/material.dart';

const String kQueueFolderName = '__queue__';
const String kQueueDisplayName = 'Queue';
const Color kQueueFolderColor = Color(0xFF14B8A6); // Teal

bool isQueueFolderName(String name) =>
    name.trim().toLowerCase() == kQueueFolderName;

String displayFolderName(String name) =>
    isQueueFolderName(name) ? kQueueDisplayName : name;

/// Returns the existing on-disk Queue folder name if `__queue__` already exists
/// in [existingFolders], defaulting to [kQueueFolderName] (`'__queue__'`).
String resolveExistingQueueFolderName(Iterable<String> existingFolders) {
  for (final folder in existingFolders) {
    if (folder.trim().toLowerCase() == kQueueFolderName) return folder;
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
