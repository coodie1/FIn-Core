import '../../core/domain/money.dart';

enum ReminderLanguage { english, romanUrdu }

class ReminderService {
  const ReminderService();

  /// Generates a polite payment reminder text message in English or Roman Urdu.
  String generateMessage({
    required String recipientName,
    required Money amount,
    String? reason,
    ReminderLanguage language = ReminderLanguage.english,
    List<String> paymentChannels = const ['EasyPaisa', 'JazzCash', 'Raast'],
  }) {
    final channelsStr = paymentChannels.isNotEmpty
        ? paymentChannels.join(' / ')
        : 'EasyPaisa / JazzCash / Raast';

    final reasonStr = (reason != null && reason.trim().isNotEmpty)
        ? reason.trim()
        : (language == ReminderLanguage.english ? 'the pending balance' : 'baqi hisab');

    if (language == ReminderLanguage.romanUrdu) {
      return 'Salam $recipientName, umeed hai aap khariat se honge. $reasonStr ke ${amount.formatted} baqi hain. Baraye meharbani jab time mile $channelsStr par bhej dein. JazakAllah!';
    } else {
      return 'Salam $recipientName! A quick friendly reminder regarding ${amount.formatted} for $reasonStr. Whenever convenient, you can transfer via $channelsStr. JazakAllah!';
    }
  }

  /// Generates a WhatsApp share URL with prefilled text.
  Uri buildWhatsAppUri({
    required String message,
    String? phoneNumber,
  }) {
    final cleanPhone = phoneNumber?.replaceAll(RegExp(r'[^0-9+]'), '') ?? '';
    final encodedText = Uri.encodeComponent(message);
    if (cleanPhone.isNotEmpty) {
      final phoneWithoutPlus = cleanPhone.startsWith('+') ? cleanPhone.substring(1) : cleanPhone;
      return Uri.parse('https://wa.me/$phoneWithoutPlus?text=$encodedText');
    }
    return Uri.parse('https://wa.me/?text=$encodedText');
  }
}
