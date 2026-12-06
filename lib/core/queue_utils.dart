import 'package:flutter/material.dart';

const String kQueueFolderName = '_queue';
const String kQueueDisplayName = 'Later';
const Color kQueueFolderColor = Color(0xFF3B82F6);

bool isQueueFolderName(String name) =>
    name.trim().toLowerCase() == kQueueFolderName;

String displayFolderName(String name) =>
    isQueueFolderName(name) ? kQueueDisplayName : name;

/// Moves the `_queue` item (if present) to index 0 while preserving the
/// relative order of all other items.
void pinQueueFirst<T>(List<T> items, String Function(T) getName) {
  final idx = items.indexWhere((item) => isQueueFolderName(getName(item)));
  if (idx > 0) {
    final queueItem = items.removeAt(idx);
    items.insert(0, queueItem);
  }
}
