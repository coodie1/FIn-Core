import 'package:uuid/uuid.dart';
import '../../core/domain/money.dart';

enum ReminderStatus {
  scheduled,
  due,
  dispatched,
  cancelled,
}

class ScheduledReminder {
  final String id;
  final String? workspaceId;
  final String recipientName;
  final String? recipientPhone;
  final Money amount;
  final String reason;
  final DateTime scheduledDate;
  final String intervalLabel;
  final String referenceId;
  final ReminderStatus status;
  final DateTime createdAt;

  ScheduledReminder({
    String? id,
    this.workspaceId,
    required this.recipientName,
    this.recipientPhone,
    required this.amount,
    required this.reason,
    required this.scheduledDate,
    required this.intervalLabel,
    String? referenceId,
    this.status = ReminderStatus.scheduled,
    DateTime? createdAt,
  })  : id = id ?? const Uuid().v4(),
        referenceId = referenceId ?? _generateRefId(),
        createdAt = createdAt ?? DateTime.now();

  static String _generateRefId() {
    final hex = DateTime.now().millisecondsSinceEpoch.toRadixString(16).toUpperCase();
    return 'UB-${hex.length > 4 ? hex.substring(hex.length - 4) : hex}';
  }

  bool get isDue =>
      status == ReminderStatus.scheduled &&
      DateTime.now().isAfter(scheduledDate);

  ScheduledReminder copyWith({
    String? workspaceId,
    String? recipientName,
    String? recipientPhone,
    Money? amount,
    String? reason,
    DateTime? scheduledDate,
    String? intervalLabel,
    String? referenceId,
    ReminderStatus? status,
  }) {
    return ScheduledReminder(
      id: id,
      workspaceId: workspaceId ?? this.workspaceId,
      recipientName: recipientName ?? this.recipientName,
      recipientPhone: recipientPhone ?? this.recipientPhone,
      amount: amount ?? this.amount,
      reason: reason ?? this.reason,
      scheduledDate: scheduledDate ?? this.scheduledDate,
      intervalLabel: intervalLabel ?? this.intervalLabel,
      referenceId: referenceId ?? this.referenceId,
      status: status ?? this.status,
      createdAt: createdAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        if (workspaceId != null) 'workspaceId': workspaceId,
        'recipientName': recipientName,
        'recipientPhone': recipientPhone,
        'amountPaisa': amount.paisa,
        'reason': reason,
        'scheduledDate': scheduledDate.toIso8601String(),
        'intervalLabel': intervalLabel,
        'referenceId': referenceId,
        'status': status.name,
        'createdAt': createdAt.toIso8601String(),
      };

  factory ScheduledReminder.fromJson(Map<String, dynamic> json) {
    return ScheduledReminder(
      id: json['id'] as String,
      workspaceId: json['workspaceId'] as String?,
      recipientName: json['recipientName'] as String,
      recipientPhone: json['recipientPhone'] as String?,
      amount: Money.fromPaisa(json['amountPaisa'] as int),
      reason: json['reason'] as String,
      scheduledDate: DateTime.parse(json['scheduledDate'] as String),
      intervalLabel: json['intervalLabel'] as String,
      referenceId: json['referenceId'] as String,
      status: ReminderStatus.values.byName(
        json['status'] as String? ?? 'scheduled',
      ),
      createdAt: DateTime.parse(json['createdAt'] as String),
    );
  }
}
