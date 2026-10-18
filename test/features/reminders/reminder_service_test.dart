import 'package:flutter_test/flutter_test.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/features/reminders/reminder_service.dart';

void main() {
  const service = ReminderService();

  test('generates formal automated bot notification in English with Ref code', () {
    final msg = service.generateMessage(
      recipientName: 'Ahmed',
      amount: Money.fromRupees(900),
      reason: 'Dinner share',
      referenceId: 'UB-7429',
      senderName: 'Umair',
      language: ReminderLanguage.english,
      formalBotStyle: true,
    );

    expect(msg, contains('🤖 [UdharBook Automated Notification]'));
    expect(msg, contains('Ref: #UB-7429'));
    expect(msg, contains('Salam Ahmed'));
    expect(msg, contains('on behalf of Umair'));
    expect(msg, contains('Rs 900'));
    expect(msg, contains('Dinner share'));
    expect(msg, contains('EasyPaisa / JazzCash / Raast'));
    expect(msg, contains('system balance notification'));
  });

  test('generates formal automated bot notification in Roman Urdu', () {
    final msg = service.generateMessage(
      recipientName: 'Ali',
      amount: Money.fromRupees(2500),
      reason: 'kiraya',
      referenceId: 'UB-1042',
      language: ReminderLanguage.romanUrdu,
      formalBotStyle: true,
    );

    expect(msg, contains('🤖 [UdharBook Automated Notice]'));
    expect(msg, contains('Ref: #UB-1042'));
    expect(msg, contains('Salam Ali'));
    expect(msg, contains('automated ledger balance notice'));
    expect(msg, contains('Rs 2,500'));
    expect(msg, contains('EasyPaisa / JazzCash / Raast'));
  });

  test('supports casual personal tone when formalBotStyle is false', () {
    final msg = service.generateMessage(
      recipientName: 'Ahmed',
      amount: Money.fromRupees(900),
      reason: 'Dinner share',
      formalBotStyle: false,
    );

    expect(msg, contains('Salam Ahmed!'));
    expect(msg, contains('A quick friendly reminder'));
    expect(msg, contains('JazakAllah!'));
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
