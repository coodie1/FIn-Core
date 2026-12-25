// ignore_for_file: deprecated_member_use, avoid_web_libraries_in_flutter

import 'dart:html' as html;
import 'dart:typed_data';

const bool isImagePickerSupported = true;

class ImageFileData {
  ImageFileData({required this.filename, required this.bytes});
  final String filename;
  final Uint8List bytes;
}

Future<ImageFileData?> pickImageFile() async {
  final input = html.FileUploadInputElement()
    ..accept = 'image/*,.png,.jpg,.jpeg,.webp';
  input.click();
  await input.onChange.first;
  final files = input.files;
  if (files == null || files.isEmpty) return null;
  final file = files.first;
  final reader = html.FileReader();
  reader.readAsArrayBuffer(file);
  await reader.onLoad.first;
  final result = reader.result;
  if (result is! ByteBuffer && result is! Uint8List && result is! List<int>) {
    return null;
  }
  Uint8List bytes;
  if (result is ByteBuffer) {
    bytes = Uint8List.view(result);
  } else if (result is Uint8List) {
    bytes = result;
  } else {
    bytes = Uint8List.fromList(result as List<int>);
  }
  return ImageFileData(filename: file.name, bytes: bytes);
}
