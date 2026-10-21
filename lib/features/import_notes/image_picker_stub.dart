import 'dart:typed_data';

class ImageFileData {
  ImageFileData({required this.filename, required this.bytes});
  final String filename;
  final Uint8List bytes;
}

Future<ImageFileData?> pickImageFile() async {
  return null;
}
