const bool isBackupIoSupported = false;

Future<void> downloadBackupFile(String filename, String json) async {
  throw UnsupportedError(
      'Browser backup download is only available in the Web app.');
}

Future<String?> pickBackupFile() async {
  throw UnsupportedError(
      'Browser backup import is only available in the Web app.');
}
