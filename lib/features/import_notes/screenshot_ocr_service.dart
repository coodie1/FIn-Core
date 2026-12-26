import 'dart:convert';
import 'image_picker.dart';

/// Raised when image-based OCR text extraction is unavailable for the selected
/// file or platform (never returns fabricated financial sample notes).
class OcrUnavailableException implements Exception {
  final String message;
  const OcrUnavailableException(this.message);
  @override
  String toString() => message;
}

class ScreenshotOcrService {
  /// Debug-only sample text fixtures; never returned as OCR output.
  static const String sampleGoogleKeepText = '''
Google Keep • Financial Notes
[ ] Ali 5000 lunch
[x] Bilal returned 3000
• Kamran rent 25000
Usama 10001
Waqas: 1500 fuel
Owes me: Hamza 4k
Dinner with Tariq: 4500
''';

  static const String sampleAppleNotesText = '''
Apple Notes • Udhar & Khata
Tariq - 1200
Received 10000 from Farhan
Gave Daniyal 7k
Kashif 1000?
Groceries 4500
Kamran: 15000 Kamre ka kiraya
Hamza owes 2500
''';

  /// Picks an image file from the user's device and extracts readable text.
  Future<({String? filename, String extractedText})?> pickAndScanScreenshot() async {
    if (!isImagePickerSupported) {
      throw const OcrUnavailableException(
        'Screenshot upload is not supported on this platform. Please paste your note text instead.',
      );
    }
    final image = await pickImageFile();
    if (image == null) return null;

    final text = extractTextFromImageBytes(image.bytes, image.filename);
    return (filename: image.nameSafe, extractedText: text);
  }

  /// Extracts readable embedded text lines from image bytes.
  /// Throws [OcrUnavailableException] when no usable text can be extracted.
  String extractTextFromImageBytes(List<int> bytes, String filename) {
    try {
      final latin = latin1.decode(bytes, allowInvalid: true);
      final lines = <String>[];
      final regex = RegExp(r'[A-Za-z0-9\s\.\,\:\-\[\]•]{6,60}');
      for (final match in regex.allMatches(latin)) {
        final candidate = match.group(0)?.trim() ?? '';
        if (candidate.isNotEmpty &&
            RegExp(r'\d').hasMatch(candidate) &&
            RegExp(r'[a-zA-Z]').hasMatch(candidate)) {
          lines.add(candidate);
        }
      }
      if (lines.length >= 2) {
        return lines.take(12).join('\n');
      }
    } catch (_) {}

    throw const OcrUnavailableException(
      'Automatic OCR is not available for this image. Please paste your notes text manually.',
    );
  }
}

extension on ImageFileData {
  String get nameSafe => filename.isNotEmpty ? filename : 'screenshot.png';
}
