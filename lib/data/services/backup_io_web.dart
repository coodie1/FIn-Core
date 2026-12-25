// ignore_for_file: deprecated_member_use, avoid_web_libraries_in_flutter

import 'dart:async';
import 'dart:html' as html;

const bool isBackupIoSupported = true;

Future<void> downloadBackupFile(String filename, String json) async {
  final blob = html.Blob([json], 'application/json');
  final url = html.Url.createObjectUrlFromBlob(blob);
  final anchor = html.AnchorElement(href: url)..download = filename;
  anchor.click();
  Timer(const Duration(seconds: 1), () => html.Url.revokeObjectUrl(url));
}

Future<String?> pickBackupFile() async {
  final input = html.FileUploadInputElement()
    ..accept = '.json,application/json';
  input.click();
  await input.onChange.first;
  final files = input.files;
  if (files == null || files.isEmpty) return null;
  final reader = html.FileReader();
  reader.readAsText(files.first);
  await reader.onLoad.first;
  final result = reader.result;
  if (result is! String) {
    throw const FormatException('The selected backup file could not be read.');
  }
  return result;
}
