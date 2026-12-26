import 'dart:typed_data';

const bool isImagePickerSupported = false;

class ImageFileData {
  ImageFileData({required this.filename, required this.bytes});
  final String filename;
  final Uint8List bytes;
}

Future<ImageFileData?> pickImageFile() async {
  return null;
}
