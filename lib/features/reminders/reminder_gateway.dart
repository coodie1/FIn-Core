import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import 'reminder_model.dart';
import 'reminder_service.dart';

abstract class IReminderGateway {
  Future<bool> dispatchReminder(ScheduledReminder reminder, String message);
}

class LocalReminderGateway implements IReminderGateway {
  final ReminderService service;

  const LocalReminderGateway({this.service = const ReminderService()});

  @override
  Future<bool> dispatchReminder(ScheduledReminder reminder, String message) async {
    final uri = service.buildWhatsAppUri(
      message: message,
      phoneNumber: reminder.recipientPhone,
    );
    if (await canLaunchUrl(uri)) {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
    return false;
  }
}

class WebhookReminderGateway implements IReminderGateway {
  final Uri webhookUrl;
  final http.Client client;

  WebhookReminderGateway({
    required this.webhookUrl,
    http.Client? client,
  }) : client = client ?? http.Client();

  @override
  Future<bool> dispatchReminder(ScheduledReminder reminder, String message) async {
    try {
      final response = await client.post(
        webhookUrl,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'referenceId': reminder.referenceId,
          'recipientName': reminder.recipientName,
          'recipientPhone': reminder.recipientPhone,
          'amountPaisa': reminder.amount.paisa,
          'message': message,
          'scheduledDate': reminder.scheduledDate.toIso8601String(),
        }),
      );
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (_) {
      return false;
    }
  }
}
