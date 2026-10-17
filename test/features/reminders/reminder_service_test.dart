import 'package:flutter_test/flutter_test.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/features/reminders/reminder_service.dart';

void main() {
  const service = ReminderService();

  test('generates polite English reminder message', () {
    final msg = service.generateMessage(
      recipientName: 'Ahmed',
      amount: Money.fromRupees(900),
      reason: 'Dinner share',
      language: ReminderLanguage.english,
    );

    expect(msg, contains('Salam Ahmed!'));
    expect(msg, contains('Rs 900'));
    expect(msg, contains('Dinner share'));
    expect(msg, contains('EasyPaisa / JazzCash / Raast'));
    expect(msg, contains('JazakAllah!'));
  });

  test('generates polite Roman Urdu reminder message', () {
    final msg = service.generateMessage(
      recipientName: 'Ali',
      amount: Money.fromRupees(2500),
      reason: 'kiraya',
      language: ReminderLanguage.romanUrdu,
    );

    expect(msg, contains('Salam Ali'));
    expect(msg, contains('Rs 2,500'));
    expect(msg, contains('kiraya'));
    expect(msg, contains('baqi hain'));
    expect(msg, contains('EasyPaisa / JazzCash / Raast'));
  });

  test('builds valid WhatsApp share URI without phone number', () {
    final uri = service.buildWhatsAppUri(
      message: 'Salam Ahmed! Reminder Rs 900',
    );

    expect(uri.scheme, 'https');
    expect(uri.host, 'wa.me');
    expect(uri.queryParameters['text'], 'Salam Ahmed! Reminder Rs 900');
  });

  test('builds valid WhatsApp share URI with phone number', () {
    final uri = service.buildWhatsAppUri(
      message: 'Salam Bilal!',
      phoneNumber: '+92 300 1234567',
    );

    expect(uri.toString(), startsWith('https://wa.me/923001234567?text=Salam%20Bilal!'));
  });
}
