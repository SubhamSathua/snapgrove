import 'dart:async';
import 'package:flutter/services.dart';
import '../models/file_delete_result.dart';
import '../models/folder_node.dart';
import '../models/move_transaction.dart';

abstract class SafHelper {
  static ({DateTime? modified, int? size})? getCachedStat(String uri) => null;
  static void clearStatCache() {}
  static Future<DateTime?> getFileModifiedDate(String uri) async => null;

  static Future<List<String>> listImages(String uri, {bool includeSubfolders = false}) async => [];
  static Future<Uint8List?> readFile(String uri) async => null;
  static Future<Uint8List?> getThumbnail(String uri, {int width = 300, int height = 400}) async => null;
  static Future<List<String>> listSubfolders(String uri) async => [];
  static Future<bool> createSubfolder(String parentUri, String name) async => false;
  static Future<MoveResult> moveFilesToFolder(String parentUri, String folderName, List<String> files) async =>
      const MoveResult(succeededRecords: []);
  static Future<bool> undoMoveFiles(String parentUri, String folderName, List<String> files, {List<MoveRecord>? records}) async => false;
  static Future<FileDeleteResult> moveToBin(String parentUri, List<String> files) async =>
      FileDeleteResult.allFailed(files);
  static Future<bool> deleteFile(String uri) async => false;
  static Future<String?> renameFile(String uri, String newName) async => null;
  static Future<bool> updateModifiedDate(String uri, DateTime newDate) async => false;
  static Future<bool> removeExifData(String uri) async => false;

  // Hierarchical Folder Tree & Management
  static Future<FolderNode?> getFolderTree(String rootUri) async => null;
  static Future<bool> createNestedFolder(String parentUri, String folderName) async => false;
  static Future<bool> renameFolderNode(String currentUri, String newName) async => false;
  static Future<bool> deleteFolderNode(String folderUri) async => false;
  static Future<List<String>> listNonImageFiles(String folderUri) async => [];
  static Future<bool> openInFileManager(String folderUri) async => false;
  static Future<bool> openImageWith(String imagePath) async => false;
}
