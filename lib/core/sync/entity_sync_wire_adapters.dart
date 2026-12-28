import 'dart:convert';
import 'dart:developer' as developer;
import 'package:hive/hive.dart';
import '../domain/entities.dart';
import '../domain/money.dart';
import '../../data/repositories/hive_repositories.dart';
import '../../features/budgeting/budget_models.dart';
import '../../features/reminders/reminder_model.dart';
import 'recurring_bill_sync_wire_adapter.dart';
import 'transaction_sync_wire_adapter.dart';

/// Shared strict wire-parsing and normalization helpers for sync adapters.
abstract final class _WireHelpers {
  static const int maxAmountPaisa = 99999999999;
  static const String defaultCurrencyCode = 'PKR';

  static String requireNonEmptyString(
    Map<String, dynamic> map,
    String field, {
    String? alias,
    int? maxLength,
  }) {
    final raw = map[field] ?? (alias != null ? map[alias] : null);
    if (raw is! String) {
      throw FormatException('Missing or non-string "$field".');
    }
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      throw FormatException('"$field" cannot be empty.');
    }
    if (maxLength != null && trimmed.length > maxLength) {
      throw FormatException('"$field" exceeds $maxLength characters.');
    }
    return trimmed;
  }

  static String? optionalTrimmedString(
    Map<String, dynamic> map,
    String field, {
    String? alias,
  }) {
    final raw = map[field] ?? (alias != null ? map[alias] : null);
    if (raw == null) return null;
    if (raw is! String) {
      throw FormatException('Expected string for "$field".');
    }
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static int requireInt(
    Object? raw,
    String field, {
    int? min,
    int? max,
  }) {
    if (raw is! int) {
      throw FormatException('Missing or non-integer "$field".');
    }
    if (min != null && raw < min) {
      throw RangeError('"$field" must be >= $min (got $raw).');
    }
    if (max != null && raw > max) {
      throw RangeError('"$field" must be <= $max (got $raw).');
    }
    return raw;
  }

  static int requirePositivePaisa(
    Map<String, dynamic> map, {
    required String wireField,
    required String localField,
  }) {
    Object? raw = map[wireField];
    if (raw == null) {
      final localVal = map[localField];
      if (localVal is int) {
        raw = localVal;
      } else if (localVal is Map) {
        raw = localVal['amountInPaisa'];
      }
    }
    return requireInt(raw, wireField, min: 1, max: maxAmountPaisa);
  }

  static int resolveOptionalNonNegativePaisa(
    Map<String, dynamic> map, {
    required String wireField,
    required String localField,
    int? fallback,
  }) {
    Object? raw = map[wireField];
    if (raw == null) {
      final localVal = map[localField];
      if (localVal is int) {
        raw = localVal;
      } else if (localVal is Map) {
        raw = localVal['amountInPaisa'];
      }
    }
    if (raw == null && fallback != null) return fallback;
    return requireInt(raw, wireField, min: 0, max: maxAmountPaisa);
  }

  static DateTime parseUtcTimestamp(
    Map<String, dynamic> map,
    List<String> keys, {
    DateTime? fallback,
    bool required = false,
  }) {
    for (final key in keys) {
      final raw = map[key];
      if (raw == null) continue;
      if (raw is! String) {
        throw FormatException('Timestamp "$key" must be an ISO-8601 string.');
      }
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      final parsed = DateTime.tryParse(trimmed);
      if (parsed == null) {
        throw FormatException('Invalid ISO-8601 timestamp for "$key": $raw.');
      }
      return parsed.toUtc();
    }
    if (fallback != null) return fallback.toUtc();
    if (required) {
      throw FormatException('Missing required timestamp (${keys.join(" / ")}).');
    }
    return DateTime.now().toUtc();
  }

  static Map<String, dynamic> tombstonePayload(
    Map<String, dynamic> payload, {
    String? fallbackEntityId,
  }) {
    final id = (payload['id'] ?? payload['entity_id'])?.toString().trim() ??
        fallbackEntityId;
    return {
      if (id != null && id.isNotEmpty) 'id': id,
      'is_deleted': true,
    };
  }

  static String? resolveWorkspaceId(
    Map<String, dynamic> payload, {
    String? fallbackWorkspaceId,
    bool required = false,
  }) {
    final wsId = optionalTrimmedString(
          payload,
          'workspace_id',
          alias: 'workspaceId',
        ) ??
        (fallbackWorkspaceId != null && fallbackWorkspaceId.trim().isNotEmpty
            ? fallbackWorkspaceId.trim()
            : null);
    if (required && (wsId == null || wsId.isEmpty)) {
      throw const FormatException('Missing required workspace_id.');
    }
    return wsId;
  }

  static bool readBool(Map<String, dynamic> map, String a, String b) {
    final val = map[a] ?? map[b];
    return val == true;
  }

  static Map<String, dynamic> withSchemaVersion(Map<String, dynamic> json) =>
      <String, dynamic>{...json, 'schemaVersion': 1};
}

/// Wire adapter for [Person] (`person` / `persons`).
class PersonSyncWireAdapter {
  static Map<String, dynamic> localToWire(
    Person person, {
    String? fallbackWorkspaceId,
  }) {
    final wsId = fallbackWorkspaceId?.trim();
    if (wsId == null || wsId.isEmpty) {
      throw const FormatException(
        'Person requires a valid workspaceId for sync wire format.',
      );
    }
    final name = person.name.trim();
    if (name.isEmpty || name.length > 200) {
      throw FormatException('Invalid person name length: ${name.length}.');
    }

    return {
      'id': person.id,
      'workspace_id': wsId,
      'name': name,
      if (person.phone != null && person.phone!.trim().isNotEmpty)
        'phone': person.phone!.trim(),
      if (person.email != null && person.email!.trim().isNotEmpty)
        'email': person.email!.trim(),
      if (person.notes != null && person.notes!.trim().isNotEmpty)
        'notes': person.notes!.trim(),
      'created_at': person.createdAt.toUtc().toIso8601String(),
      'updated_at': person.updatedAt.toUtc().toIso8601String(),
      if (person.isDemo) 'is_demo': true,
    };
  }

  static Map<String, dynamic> normalizeOutbound(
    Map<String, dynamic> payload, {
    String? fallbackWorkspaceId,
    String? fallbackEntityId,
    DateTime? fallbackTimestamp,
  }) {
    if (payload['is_deleted'] == true || payload['action'] == 'delete') {
      return _WireHelpers.tombstonePayload(
        payload,
        fallbackEntityId: fallbackEntityId,
      );
    }

    final id = _WireHelpers.optionalTrimmedString(
          payload,
          'id',
          alias: 'entity_id',
        ) ??
        fallbackEntityId;
    final wsId = _WireHelpers.resolveWorkspaceId(
      payload,
      fallbackWorkspaceId: fallbackWorkspaceId,
      required: true,
    )!;
    final name = _WireHelpers.requireNonEmptyString(
      payload,
      'name',
      maxLength: 200,
    );
    final phone = _WireHelpers.optionalTrimmedString(payload, 'phone');
    final email = _WireHelpers.optionalTrimmedString(payload, 'email');
    final notes = _WireHelpers.optionalTrimmedString(payload, 'notes');
    final createdAt = _WireHelpers.parseUtcTimestamp(
      payload,
      const ['created_at', 'createdAt', 'updated_at', 'updatedAt'],
      fallback: fallbackTimestamp ?? DateTime.now().toUtc(),
    );
    final updatedAt = _WireHelpers.parseUtcTimestamp(
      payload,
      const ['updated_at', 'updatedAt'],
      fallback: createdAt,
    );

    return {
      if (id != null) 'id': id,
      'workspace_id': wsId,
      'name': name,
      if (phone != null) 'phone': phone,
      if (email != null) 'email': email,
      if (notes != null) 'notes': notes,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
      if (_WireHelpers.readBool(payload, 'is_demo', 'isDemo')) 'is_demo': true,
    };
  }

  static Person wireToLocal(Map<String, dynamic> wirePayload) {
    final id = _WireHelpers.requireNonEmptyString(wirePayload, 'id');
    final name = _WireHelpers.requireNonEmptyString(
      wirePayload,
      'name',
      maxLength: 200,
    );
    final phone = _WireHelpers.optionalTrimmedString(wirePayload, 'phone');
    final email = _WireHelpers.optionalTrimmedString(wirePayload, 'email');
    final notes = _WireHelpers.optionalTrimmedString(wirePayload, 'notes');
    final updatedAt = _WireHelpers.parseUtcTimestamp(
      wirePayload,
      const ['updated_at', 'updatedAt', 'created_at', 'createdAt'],
    );
    final createdAt = _WireHelpers.parseUtcTimestamp(
      wirePayload,
      const ['created_at', 'createdAt'],
      fallback: updatedAt,
    );
    return Person(
      id: id,
      name: name,
      phone: phone,
      email: email,
      notes: notes,
      createdAt: createdAt,
      updatedAt: updatedAt,
      isDemo: _WireHelpers.readBool(wirePayload, 'is_demo', 'isDemo'),
    );
  }

  static Map<String, dynamic> wireToLocalJson(
    Map<String, dynamic> wirePayload,
  ) =>
      wireToLocal(wirePayload).toJson();

  static Map<String, dynamic>? tryWireToLocalJson(
    Map<String, dynamic> wirePayload,
  ) {
    try {
      return wireToLocalJson(wirePayload);
    } catch (_) {
      return null;
    }
  }
}

/// Wire adapter for [SharedExpense] (`shared_expense` / `shared_expenses`).
class SharedExpenseSyncWireAdapter {
  static Map<String, dynamic> localToWire(
    SharedExpense expense, {
    String? fallbackWorkspaceId,
  }) {
    final wsId = expense.workspaceId ?? fallbackWorkspaceId;
    if (wsId == null || wsId.trim().isEmpty) {
      throw const FormatException(
        'SharedExpense requires a valid workspaceId for sync wire format.',
      );
    }
    final desc = expense.description.trim();
    if (desc.isEmpty) {
      throw const FormatException('SharedExpense description cannot be empty.');
    }
    final totalPaisa = expense.totalAmount.paisa;
    if (totalPaisa <= 0 || totalPaisa > _WireHelpers.maxAmountPaisa) {
      throw RangeError('Invalid SharedExpense total_paisa: $totalPaisa');
    }

    return {
      'id': expense.id,
      'workspace_id': wsId.trim(),
      if (expense.transactionId != null &&
          expense.transactionId!.trim().isNotEmpty)
        'transaction_id': expense.transactionId!.trim(),
      'description': desc,
      'total_paisa': totalPaisa,
      'currency_code': _WireHelpers.defaultCurrencyCode,
      'split_method': expense.splitMethod.name,
      'date': expense.date.toUtc().toIso8601String(),
      'created_at': expense.createdAt.toUtc().toIso8601String(),
      'participants': expense.participants.map((p) {
        return {
          'person_id': p.personId,
          'assigned_share_paisa': p.assignedShare.paisa,
          'actual_contribution_paisa': p.actualContribution.paisa,
          'currency_code': _WireHelpers.defaultCurrencyCode,
        };
      }).toList(),
      if (expense.isDemo) 'is_demo': true,
    };
  }

  static Map<String, dynamic> normalizeOutbound(
    Map<String, dynamic> payload, {
    String? fallbackWorkspaceId,
    String? fallbackEntityId,
    DateTime? fallbackTimestamp,
  }) {
    if (payload['is_deleted'] == true || payload['action'] == 'delete') {
      return _WireHelpers.tombstonePayload(
        payload,
        fallbackEntityId: fallbackEntityId,
      );
    }

    final id = _WireHelpers.optionalTrimmedString(
          payload,
          'id',
          alias: 'entity_id',
        ) ??
        fallbackEntityId;
    final wsId = _WireHelpers.resolveWorkspaceId(
      payload,
      fallbackWorkspaceId: fallbackWorkspaceId,
      required: true,
    )!;
    final transactionId = _WireHelpers.optionalTrimmedString(
      payload,
      'transaction_id',
      alias: 'transactionId',
    );
    final description = _WireHelpers.requireNonEmptyString(payload, 'description');
    final totalPaisa = _WireHelpers.requirePositivePaisa(
      payload,
      wireField: 'total_paisa',
      localField: 'totalAmount',
    );
    final splitMethodRaw = _WireHelpers.requireNonEmptyString(
      payload,
      'split_method',
      alias: 'splitMethod',
    );
    final splitMethod = SplitMethod.values.byName(splitMethodRaw);
    final date = _WireHelpers.parseUtcTimestamp(
      payload,
      const ['date'],
      fallback: fallbackTimestamp ?? DateTime.now().toUtc(),
    );
    final createdAt = _WireHelpers.parseUtcTimestamp(
      payload,
      const ['created_at', 'createdAt'],
      fallback: date,
    );

    final participantsRaw = payload['participants'];
    if (participantsRaw is! List || participantsRaw.isEmpty) {
      throw const FormatException(
        'SharedExpense requires a non-empty participants list.',
      );
    }
    final participants = participantsRaw.map((rawItem) {
      if (rawItem is! Map) {
        throw const FormatException('SharedExpense participant must be an object.');
      }
      final pMap = Map<String, dynamic>.from(rawItem);
      final personId = _WireHelpers.requireNonEmptyString(
        pMap,
        'person_id',
        alias: 'personId',
      );
      final assignedSharePaisa = _WireHelpers.resolveOptionalNonNegativePaisa(
        pMap,
        wireField: 'assigned_share_paisa',
        localField: 'assignedShare',
      );
      final actualContribPaisa = _WireHelpers.resolveOptionalNonNegativePaisa(
        pMap,
        wireField: 'actual_contribution_paisa',
        localField: 'actualContribution',
        fallback: 0,
      );
      return {
        'person_id': personId,
        'assigned_share_paisa': assignedSharePaisa,
        'actual_contribution_paisa': actualContribPaisa,
        'currency_code': _WireHelpers.defaultCurrencyCode,
      };
    }).toList();

    return {
      if (id != null) 'id': id,
      'workspace_id': wsId,
      if (transactionId != null) 'transaction_id': transactionId,
      'description': description,
      'total_paisa': totalPaisa,
      'currency_code':
          _WireHelpers.optionalTrimmedString(payload, 'currency_code') ??
              _WireHelpers.defaultCurrencyCode,
      'split_method': splitMethod.name,
      'date': date.toIso8601String(),
      'created_at': createdAt.toIso8601String(),
      'participants': participants,
      if (_WireHelpers.readBool(payload, 'is_demo', 'isDemo')) 'is_demo': true,
    };
  }

  static SharedExpense wireToLocal(
    Map<String, dynamic> wirePayload, {
    String? fallbackWorkspaceId,
  }) {
    final id = _WireHelpers.requireNonEmptyString(wirePayload, 'id');
    final wsId = _WireHelpers.resolveWorkspaceId(
      wirePayload,
      fallbackWorkspaceId: fallbackWorkspaceId,
    );
    final transactionId = _WireHelpers.optionalTrimmedString(
      wirePayload,
      'transaction_id',
      alias: 'transactionId',
    );
    final description =
        _WireHelpers.requireNonEmptyString(wirePayload, 'description');
    final totalPaisa = _WireHelpers.requirePositivePaisa(
      wirePayload,
      wireField: 'total_paisa',
      localField: 'totalAmount',
    );
    final splitMethodRaw = _WireHelpers.requireNonEmptyString(
      wirePayload,
      'split_method',
      alias: 'splitMethod',
    );
    final splitMethod = SplitMethod.values.byName(splitMethodRaw);
    final date = _WireHelpers.parseUtcTimestamp(
      wirePayload,
      const ['date'],
      required: true,
    );
    final createdAt = _WireHelpers.parseUtcTimestamp(
      wirePayload,
      const ['created_at', 'createdAt', 'updated_at', 'updatedAt'],
      fallback: date,
    );

    final participantsRaw = wirePayload['participants'];
    if (participantsRaw is! List || participantsRaw.isEmpty) {
      throw const FormatException(
        'SharedExpense wire payload requires non-empty participants.',
      );
    }
    final participants = participantsRaw.map((rawItem) {
      if (rawItem is! Map) {
        throw const FormatException('Participant entry must be a Map.');
      }
      final pMap = Map<String, dynamic>.from(rawItem);
      final personId = _WireHelpers.requireNonEmptyString(
        pMap,
        'person_id',
        alias: 'personId',
      );
      final assignedShare = _WireHelpers.resolveOptionalNonNegativePaisa(
        pMap,
        wireField: 'assigned_share_paisa',
        localField: 'assignedShare',
      );
      final actualContribution = _WireHelpers.resolveOptionalNonNegativePaisa(
        pMap,
        wireField: 'actual_contribution_paisa',
        localField: 'actualContribution',
        fallback: 0,
      );
      return ExpenseParticipant(
        personId: personId,
        assignedShare: Money.fromPaisa(assignedShare),
        actualContribution: Money.fromPaisa(actualContribution),
      );
    }).toList();

    return SharedExpense(
      id: id,
      workspaceId: wsId,
      transactionId: transactionId,
      description: description,
      totalAmount: Money.fromPaisa(totalPaisa),
      splitMethod: splitMethod,
      participants: participants,
      date: date,
      createdAt: createdAt,
      isDemo: _WireHelpers.readBool(wirePayload, 'is_demo', 'isDemo'),
    );
  }

  static Map<String, dynamic> wireToLocalJson(
    Map<String, dynamic> wirePayload, {
    String? fallbackWorkspaceId,
  }) =>
      wireToLocal(
        wirePayload,
        fallbackWorkspaceId: fallbackWorkspaceId,
      ).toJson();

  static Map<String, dynamic>? tryWireToLocalJson(
    Map<String, dynamic> wirePayload, {
    String? fallbackWorkspaceId,
  }) {
    try {
      return wireToLocalJson(
        wirePayload,
        fallbackWorkspaceId: fallbackWorkspaceId,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Wire adapter for [Workspace] (`workspace` / `workspaces`).
class WorkspaceSyncWireAdapter {
  static Map<String, dynamic> localToWire(Workspace workspace) {
    final name = workspace.name.trim();
    if (name.isEmpty) {
      throw const FormatException('Workspace name cannot be empty.');
    }
    return {
      'id': workspace.id,
      'name': name,
      'type': workspace.type.name,
      'color': workspace.color,
      if (workspace.description != null &&
          workspace.description!.trim().isNotEmpty)
        'description': workspace.description!.trim(),
      'created_at': workspace.createdAt.toUtc().toIso8601String(),
      if (workspace.isDemo) 'is_demo': true,
    };
  }

  static Map<String, dynamic> normalizeOutbound(
    Map<String, dynamic> payload, {
    String? fallbackEntityId,
    DateTime? fallbackTimestamp,
  }) {
    if (payload['is_deleted'] == true || payload['action'] == 'delete') {
      return _WireHelpers.tombstonePayload(
        payload,
        fallbackEntityId: fallbackEntityId,
      );
    }

    final id = _WireHelpers.optionalTrimmedString(
          payload,
          'id',
          alias: 'entity_id',
        ) ??
        fallbackEntityId;
    final name = _WireHelpers.requireNonEmptyString(payload, 'name');
    final typeRaw = _WireHelpers.optionalTrimmedString(payload, 'type') ??
        WorkspaceType.personal.name;
    final type = WorkspaceType.values.byName(typeRaw);
    final color =
        _WireHelpers.optionalTrimmedString(payload, 'color') ?? '#0F766E';
    final description =
        _WireHelpers.optionalTrimmedString(payload, 'description');
    final createdAt = _WireHelpers.parseUtcTimestamp(
      payload,
      const ['created_at', 'createdAt', 'updated_at', 'updatedAt'],
      fallback: fallbackTimestamp ?? DateTime.now().toUtc(),
    );

    return {
      if (id != null) 'id': id,
      'name': name,
      'type': type.name,
      'color': color,
      if (description != null) 'description': description,
      'created_at': createdAt.toIso8601String(),
      if (_WireHelpers.readBool(payload, 'is_demo', 'isDemo')) 'is_demo': true,
    };
  }

  static Workspace wireToLocal(Map<String, dynamic> wirePayload) {
    final id = _WireHelpers.requireNonEmptyString(wirePayload, 'id');
    final name = _WireHelpers.requireNonEmptyString(wirePayload, 'name');
    final typeRaw =
        _WireHelpers.optionalTrimmedString(wirePayload, 'type') ??
            WorkspaceType.personal.name;
    final type = WorkspaceType.values.byName(typeRaw);
    final color =
        _WireHelpers.optionalTrimmedString(wirePayload, 'color') ?? '#0F766E';
    final description =
        _WireHelpers.optionalTrimmedString(wirePayload, 'description');
    final createdAt = _WireHelpers.parseUtcTimestamp(
      wirePayload,
      const ['created_at', 'createdAt', 'updated_at', 'updatedAt'],
    );
    return Workspace(
      id: id,
      name: name,
      type: type,
      color: color,
      description: description,
      createdAt: createdAt,
      isDemo: _WireHelpers.readBool(wirePayload, 'is_demo', 'isDemo'),
    );
  }

  static Map<String, dynamic> wireToLocalJson(
    Map<String, dynamic> wirePayload,
  ) =>
      wireToLocal(wirePayload).toJson();

  static Map<String, dynamic>? tryWireToLocalJson(
    Map<String, dynamic> wirePayload,
  ) {
    try {
      return wireToLocalJson(wirePayload);
    } catch (_) {
      return null;
    }
  }
}

/// Wire adapter for [Settlement] (`settlement` / `settlements`).
class SettlementSyncWireAdapter {
  static Map<String, dynamic> localToWire(
    Settlement settlement, {
    String? fallbackWorkspaceId,
  }) {
    final wsId =
        settlement.workspaceId?.trim() ?? fallbackWorkspaceId?.trim();
    if (wsId == null || wsId.isEmpty) {
      throw const FormatException(
        'Settlement requires a valid workspaceId for sync wire format.',
      );
    }
    if (settlement.fromPersonId == settlement.toPersonId) {
      throw const FormatException(
        'Settlement fromPersonId and toPersonId cannot be the same.',
      );
    }
    final paisa = settlement.amount.paisa;
    if (paisa <= 0 || paisa > _WireHelpers.maxAmountPaisa) {
      throw RangeError('Invalid Settlement amount_paisa: $paisa');
    }

    return {
      'id': settlement.id,
      'workspace_id': wsId,
      'from_person_id': settlement.fromPersonId,
      'to_person_id': settlement.toPersonId,
      'amount_paisa': paisa,
      'currency_code': _WireHelpers.defaultCurrencyCode,
      'created_at': settlement.createdAt.toUtc().toIso8601String(),
      if (settlement.isDemo) 'is_demo': true,
    };
  }

  static Map<String, dynamic> normalizeOutbound(
    Map<String, dynamic> payload, {
    String? fallbackWorkspaceId,
    String? fallbackEntityId,
    DateTime? fallbackTimestamp,
  }) {
    if (payload['is_deleted'] == true || payload['action'] == 'delete') {
      return _WireHelpers.tombstonePayload(
        payload,
        fallbackEntityId: fallbackEntityId,
      );
    }

    final id = _WireHelpers.optionalTrimmedString(
          payload,
          'id',
          alias: 'entity_id',
        ) ??
        fallbackEntityId;
    final wsId = _WireHelpers.resolveWorkspaceId(
      payload,
      fallbackWorkspaceId: fallbackWorkspaceId,
      required: true,
    )!;
    final fromPersonId = _WireHelpers.requireNonEmptyString(
      payload,
      'from_person_id',
      alias: 'fromPersonId',
    );
    final toPersonId = _WireHelpers.requireNonEmptyString(
      payload,
      'to_person_id',
      alias: 'toPersonId',
    );
    if (fromPersonId == toPersonId) {
      throw const FormatException(
        'Settlement payer and recipient cannot be the same person.',
      );
    }
    final amountPaisa = _WireHelpers.requirePositivePaisa(
      payload,
      wireField: 'amount_paisa',
      localField: 'amount',
    );
    final createdAt = _WireHelpers.parseUtcTimestamp(
      payload,
      const ['created_at', 'createdAt', 'updated_at', 'updatedAt'],
      fallback: fallbackTimestamp ?? DateTime.now().toUtc(),
    );

    return {
      if (id != null) 'id': id,
      'workspace_id': wsId,
      'from_person_id': fromPersonId,
      'to_person_id': toPersonId,
      'amount_paisa': amountPaisa,
      'currency_code':
          _WireHelpers.optionalTrimmedString(payload, 'currency_code') ??
              _WireHelpers.defaultCurrencyCode,
      'created_at': createdAt.toIso8601String(),
      if (_WireHelpers.readBool(payload, 'is_demo', 'isDemo')) 'is_demo': true,
    };
  }

  static Settlement wireToLocal(Map<String, dynamic> wirePayload) {
    final id = _WireHelpers.requireNonEmptyString(wirePayload, 'id');
    final fromPersonId = _WireHelpers.requireNonEmptyString(
      wirePayload,
      'from_person_id',
      alias: 'fromPersonId',
    );
    final toPersonId = _WireHelpers.requireNonEmptyString(
      wirePayload,
      'to_person_id',
      alias: 'toPersonId',
    );
    if (fromPersonId == toPersonId) {
      throw const FormatException(
        'Settlement payer and recipient cannot be the same person.',
      );
    }
    final amountPaisa = _WireHelpers.requirePositivePaisa(
      wirePayload,
      wireField: 'amount_paisa',
      localField: 'amount',
    );
    final createdAt = _WireHelpers.parseUtcTimestamp(
      wirePayload,
      const ['created_at', 'createdAt', 'updated_at', 'updatedAt'],
    );
    final wsId = _WireHelpers.optionalTrimmedString(
      wirePayload,
      'workspace_id',
      alias: 'workspaceId',
    );
    return Settlement(
      id: id,
      workspaceId: wsId,
      fromPersonId: fromPersonId,
      toPersonId: toPersonId,
      amount: Money.fromPaisa(amountPaisa),
      createdAt: createdAt,
      isDemo: _WireHelpers.readBool(wirePayload, 'is_demo', 'isDemo'),
    );
  }

  static Map<String, dynamic> wireToLocalJson(
    Map<String, dynamic> wirePayload,
  ) =>
      wireToLocal(wirePayload).toJson();

  static Map<String, dynamic>? tryWireToLocalJson(
    Map<String, dynamic> wirePayload,
  ) {
    try {
      return wireToLocalJson(wirePayload);
    } catch (_) {
      return null;
    }
  }
}

/// Wire adapter for [ScheduledReminder] (`reminder` / `reminders`).
class ReminderSyncWireAdapter {
  static Map<String, dynamic> localToWire(
    ScheduledReminder reminder, {
    String? fallbackWorkspaceId,
  }) {
    final wsId = reminder.workspaceId?.trim() ?? fallbackWorkspaceId?.trim();
    if (wsId == null || wsId.isEmpty) {
      throw const FormatException(
        'Reminder requires a valid workspaceId for sync wire format.',
      );
    }
    final recipientName = reminder.recipientName.trim();
    if (recipientName.isEmpty) {
      throw const FormatException('Reminder recipientName cannot be empty.');
    }
    final paisa = reminder.amount.paisa;
    if (paisa <= 0 || paisa > _WireHelpers.maxAmountPaisa) {
      throw RangeError('Invalid Reminder amount_paisa: $paisa');
    }

    return {
      'id': reminder.id,
      'workspace_id': wsId,
      'recipient_name': recipientName,
      if (reminder.recipientPhone != null &&
          reminder.recipientPhone!.trim().isNotEmpty)
        'recipient_phone': reminder.recipientPhone!.trim(),
      'amount_paisa': paisa,
      'currency_code': _WireHelpers.defaultCurrencyCode,
      'reason': reminder.reason.trim(),
      'scheduled_date': reminder.scheduledDate.toUtc().toIso8601String(),
      'interval_label': reminder.intervalLabel.trim(),
      'reference_id': reminder.referenceId.trim(),
      'status': reminder.status.name,
      'created_at': reminder.createdAt.toUtc().toIso8601String(),
    };
  }

  static Map<String, dynamic> normalizeOutbound(
    Map<String, dynamic> payload, {
    String? fallbackWorkspaceId,
    String? fallbackEntityId,
    DateTime? fallbackTimestamp,
  }) {
    if (payload['is_deleted'] == true || payload['action'] == 'delete') {
      return _WireHelpers.tombstonePayload(
        payload,
        fallbackEntityId: fallbackEntityId,
      );
    }

    final id = _WireHelpers.optionalTrimmedString(
          payload,
          'id',
          alias: 'entity_id',
        ) ??
        fallbackEntityId;
    final wsId = _WireHelpers.resolveWorkspaceId(
      payload,
      fallbackWorkspaceId: fallbackWorkspaceId,
      required: true,
    )!;
    final recipientName = _WireHelpers.requireNonEmptyString(
      payload,
      'recipient_name',
      alias: 'recipientName',
    );
    final recipientPhone = _WireHelpers.optionalTrimmedString(
      payload,
      'recipient_phone',
      alias: 'recipientPhone',
    );
    final amountPaisa = _WireHelpers.requirePositivePaisa(
      payload,
      wireField: 'amount_paisa',
      localField: 'amountPaisa',
    );
    final reason = _WireHelpers.optionalTrimmedString(payload, 'reason') ?? '';
    final scheduledDate = _WireHelpers.parseUtcTimestamp(
      payload,
      const ['scheduled_date', 'scheduledDate'],
      required: true,
    );
    final intervalLabel = _WireHelpers.optionalTrimmedString(
          payload,
          'interval_label',
          alias: 'intervalLabel',
        ) ??
        '3 Days';
    final referenceId = _WireHelpers.optionalTrimmedString(
          payload,
          'reference_id',
          alias: 'referenceId',
        ) ??
        (id != null ? 'UB-${id.substring(0, id.length >= 4 ? 4 : id.length)}' : 'UB-SYNC');
    final statusRaw =
        _WireHelpers.optionalTrimmedString(payload, 'status') ??
            ReminderStatus.scheduled.name;
    final status = ReminderStatus.values.byName(statusRaw);
    final createdAt = _WireHelpers.parseUtcTimestamp(
      payload,
      const ['created_at', 'createdAt', 'updated_at', 'updatedAt'],
      fallback: fallbackTimestamp ?? scheduledDate,
    );

    return {
      if (id != null) 'id': id,
      'workspace_id': wsId,
      'recipient_name': recipientName,
      if (recipientPhone != null) 'recipient_phone': recipientPhone,
      'amount_paisa': amountPaisa,
      'currency_code':
          _WireHelpers.optionalTrimmedString(payload, 'currency_code') ??
              _WireHelpers.defaultCurrencyCode,
      'reason': reason,
      'scheduled_date': scheduledDate.toIso8601String(),
      'interval_label': intervalLabel,
      'reference_id': referenceId,
      'status': status.name,
      'created_at': createdAt.toIso8601String(),
    };
  }

  static ScheduledReminder wireToLocal(Map<String, dynamic> wirePayload) {
    final id = _WireHelpers.requireNonEmptyString(wirePayload, 'id');
    final recipientName = _WireHelpers.requireNonEmptyString(
      wirePayload,
      'recipient_name',
      alias: 'recipientName',
    );
    final recipientPhone = _WireHelpers.optionalTrimmedString(
      wirePayload,
      'recipient_phone',
      alias: 'recipientPhone',
    );
    final amountPaisa = _WireHelpers.requirePositivePaisa(
      wirePayload,
      wireField: 'amount_paisa',
      localField: 'amountPaisa',
    );
    final reason =
        _WireHelpers.optionalTrimmedString(wirePayload, 'reason') ?? '';
    final scheduledDate = _WireHelpers.parseUtcTimestamp(
      wirePayload,
      const ['scheduled_date', 'scheduledDate'],
      required: true,
    );
    final intervalLabel = _WireHelpers.requireNonEmptyString(
      wirePayload,
      'interval_label',
      alias: 'intervalLabel',
    );
    final referenceId = _WireHelpers.requireNonEmptyString(
      wirePayload,
      'reference_id',
      alias: 'referenceId',
    );
    final statusRaw =
        _WireHelpers.optionalTrimmedString(wirePayload, 'status') ??
            ReminderStatus.scheduled.name;
    final status = ReminderStatus.values.byName(statusRaw);
    final createdAt = _WireHelpers.parseUtcTimestamp(
      wirePayload,
      const ['created_at', 'createdAt', 'updated_at', 'updatedAt'],
      fallback: scheduledDate,
    );
    final wsId = _WireHelpers.optionalTrimmedString(
      wirePayload,
      'workspace_id',
      alias: 'workspaceId',
    );

    return ScheduledReminder(
      id: id,
      workspaceId: wsId,
      recipientName: recipientName,
      recipientPhone: recipientPhone,
      amount: Money.fromPaisa(amountPaisa),
      reason: reason,
      scheduledDate: scheduledDate,
      intervalLabel: intervalLabel,
      referenceId: referenceId,
      status: status,
      createdAt: createdAt,
    );
  }

  static Map<String, dynamic> wireToLocalJson(
    Map<String, dynamic> wirePayload,
  ) =>
      _WireHelpers.withSchemaVersion(wireToLocal(wirePayload).toJson());

  static Map<String, dynamic>? tryWireToLocalJson(
    Map<String, dynamic> wirePayload,
  ) {
    try {
      return wireToLocalJson(wirePayload);
    } catch (_) {
      return null;
    }
  }
}

/// Wire adapter for [CategoryBudget] (`budget` / `category_budget` / `category_budgets`).
class BudgetSyncWireAdapter {
  static double _parseAlertThreshold(Map<String, dynamic> map) {
    final raw = map['alert_threshold'] ?? map['alertThreshold'];
    if (raw == null) return 0.8;
    if (raw is! num) {
      throw FormatException('Invalid numeric alert_threshold: $raw');
    }
    final val = raw.toDouble();
    if (val < 0.0 || val > 1.0) {
      throw RangeError('alert_threshold must be between 0.0 and 1.0: $val');
    }
    return val;
  }

  static Map<String, dynamic> localToWire(
    CategoryBudget budget, {
    String? fallbackWorkspaceId,
  }) {
    final wsId = budget.workspaceId ?? fallbackWorkspaceId;
    final category = budget.category.trim();
    if (category.isEmpty) {
      throw const FormatException('CategoryBudget category cannot be empty.');
    }
    if (budget.month < 1 || budget.month > 12) {
      throw RangeError('CategoryBudget month out of range: ${budget.month}');
    }
    if (budget.year < 2020 || budget.year > 2100) {
      throw RangeError('CategoryBudget year out of range: ${budget.year}');
    }
    final limitPaisa = budget.limitAmount.paisa;
    if (limitPaisa <= 0 || limitPaisa > _WireHelpers.maxAmountPaisa) {
      throw RangeError('Invalid CategoryBudget limit_paisa: $limitPaisa');
    }
    if (budget.alertThreshold < 0.0 || budget.alertThreshold > 1.0) {
      throw RangeError(
        'Invalid CategoryBudget alert_threshold: ${budget.alertThreshold}',
      );
    }

    return {
      'id': budget.id,
      if (wsId != null && wsId.trim().isNotEmpty) 'workspace_id': wsId.trim(),
      'category': category,
      'month': budget.month,
      'year': budget.year,
      'limit_paisa': limitPaisa,
      'currency_code': _WireHelpers.defaultCurrencyCode,
      'alert_threshold': budget.alertThreshold,
      if (budget.isDemo) 'is_demo': true,
    };
  }

  static Map<String, dynamic> normalizeOutbound(
    Map<String, dynamic> payload, {
    String? fallbackWorkspaceId,
    String? fallbackEntityId,
  }) {
    if (payload['is_deleted'] == true || payload['action'] == 'delete') {
      return _WireHelpers.tombstonePayload(
        payload,
        fallbackEntityId: fallbackEntityId,
      );
    }

    final id = _WireHelpers.optionalTrimmedString(
          payload,
          'id',
          alias: 'entity_id',
        ) ??
        fallbackEntityId;
    final wsId = _WireHelpers.resolveWorkspaceId(
      payload,
      fallbackWorkspaceId: fallbackWorkspaceId,
    );
    final category = _WireHelpers.requireNonEmptyString(payload, 'category');
    final month = _WireHelpers.requireInt(
      payload['month'],
      'month',
      min: 1,
      max: 12,
    );
    final year = _WireHelpers.requireInt(
      payload['year'],
      'year',
      min: 2020,
      max: 2100,
    );
    final limitPaisa = _WireHelpers.requirePositivePaisa(
      payload,
      wireField: 'limit_paisa',
      localField: 'limitPaisa',
    );
    final alertThreshold = _parseAlertThreshold(payload);

    return {
      if (id != null) 'id': id,
      if (wsId != null) 'workspace_id': wsId,
      'category': category,
      'month': month,
      'year': year,
      'limit_paisa': limitPaisa,
      'currency_code':
          _WireHelpers.optionalTrimmedString(payload, 'currency_code') ??
              _WireHelpers.defaultCurrencyCode,
      'alert_threshold': alertThreshold,
      if (_WireHelpers.readBool(payload, 'is_demo', 'isDemo')) 'is_demo': true,
    };
  }

  static CategoryBudget wireToLocal(
    Map<String, dynamic> wirePayload, {
    String? fallbackWorkspaceId,
  }) {
    final id = _WireHelpers.requireNonEmptyString(wirePayload, 'id');
    final wsId = _WireHelpers.resolveWorkspaceId(
      wirePayload,
      fallbackWorkspaceId: fallbackWorkspaceId,
    );
    final category = _WireHelpers.requireNonEmptyString(wirePayload, 'category');
    final month = _WireHelpers.requireInt(
      wirePayload['month'],
      'month',
      min: 1,
      max: 12,
    );
    final year = _WireHelpers.requireInt(
      wirePayload['year'],
      'year',
      min: 2020,
      max: 2100,
    );
    final limitPaisa = _WireHelpers.requirePositivePaisa(
      wirePayload,
      wireField: 'limit_paisa',
      localField: 'limitPaisa',
    );
    final alertThreshold = _parseAlertThreshold(wirePayload);

    return CategoryBudget(
      id: id,
      workspaceId: wsId,
      category: category,
      month: month,
      year: year,
      limitAmount: Money.fromPaisa(limitPaisa),
      alertThreshold: alertThreshold,
      isDemo: _WireHelpers.readBool(wirePayload, 'is_demo', 'isDemo'),
    );
  }

  static Map<String, dynamic> wireToLocalJson(
    Map<String, dynamic> wirePayload, {
    String? fallbackWorkspaceId,
  }) =>
      _WireHelpers.withSchemaVersion(
        wireToLocal(
          wirePayload,
          fallbackWorkspaceId: fallbackWorkspaceId,
        ).toJson(),
      );

  static Map<String, dynamic>? tryWireToLocalJson(
    Map<String, dynamic> wirePayload, {
    String? fallbackWorkspaceId,
  }) {
    try {
      return wireToLocalJson(
        wirePayload,
        fallbackWorkspaceId: fallbackWorkspaceId,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Shared inbound/outbound wire dispatcher used by `main.dart` and `SyncEngine`.
class EntitySyncWireDispatcher {
  /// Resolves wire or local aliases to canonical singular entity types, or `null`
  /// if [entityType] is unknown/unsupported.
  static String? canonicalEntityType(String entityType) {
    switch (entityType.trim()) {
      case 'person':
      case 'persons':
        return 'person';
      case 'transaction':
      case 'transactions':
      case 'ledger_transactions':
        return 'transaction';
      case 'shared_expense':
      case 'shared_expenses':
        return 'shared_expense';
      case 'workspace':
      case 'workspaces':
        return 'workspace';
      case 'settlement':
      case 'settlements':
        return 'settlement';
      case 'reminder':
      case 'reminders':
        return 'reminder';
      case 'recurring_bill':
      case 'recurring_bills':
        return 'recurring_bill';
      case 'budget':
      case 'category_budget':
      case 'category_budgets':
        return 'category_budget';
      default:
        return null;
    }
  }

  /// Normalizes an outbound local or wire snapshot into server snake_case wire format.
  static Map<String, dynamic> normalizeOutbound({
    required String entityType,
    required Map<String, dynamic> payload,
    String? fallbackWorkspaceId,
    String? fallbackEntityId,
    DateTime? fallbackTimestamp,
  }) {
    final canonical = canonicalEntityType(entityType);
    if (canonical == null) {
      throw FormatException('Unsupported outbound sync entity type: $entityType');
    }
    switch (canonical) {
      case 'person':
        return PersonSyncWireAdapter.normalizeOutbound(
          payload,
          fallbackWorkspaceId: fallbackWorkspaceId,
          fallbackEntityId: fallbackEntityId,
          fallbackTimestamp: fallbackTimestamp,
        );
      case 'transaction':
        return TransactionSyncWireAdapter.normalizeOutbound(
          payload,
          fallbackWorkspaceId: fallbackWorkspaceId,
          fallbackEntityId: fallbackEntityId,
          fallbackTimestamp: fallbackTimestamp,
        );
      case 'shared_expense':
        return SharedExpenseSyncWireAdapter.normalizeOutbound(
          payload,
          fallbackWorkspaceId: fallbackWorkspaceId,
          fallbackEntityId: fallbackEntityId,
          fallbackTimestamp: fallbackTimestamp,
        );
      case 'workspace':
        return WorkspaceSyncWireAdapter.normalizeOutbound(
          payload,
          fallbackEntityId: fallbackEntityId,
          fallbackTimestamp: fallbackTimestamp,
        );
      case 'settlement':
        return SettlementSyncWireAdapter.normalizeOutbound(
          payload,
          fallbackWorkspaceId: fallbackWorkspaceId,
          fallbackEntityId: fallbackEntityId,
          fallbackTimestamp: fallbackTimestamp,
        );
      case 'reminder':
        return ReminderSyncWireAdapter.normalizeOutbound(
          payload,
          fallbackWorkspaceId: fallbackWorkspaceId,
          fallbackEntityId: fallbackEntityId,
          fallbackTimestamp: fallbackTimestamp,
        );
      case 'recurring_bill':
        return RecurringBillSyncWireAdapter.normalizeOutbound(
          payload,
          fallbackWorkspaceId: fallbackWorkspaceId,
          fallbackEntityId: fallbackEntityId,
          fallbackTimestamp: fallbackTimestamp,
        );
      case 'category_budget':
        return BudgetSyncWireAdapter.normalizeOutbound(
          payload,
          fallbackWorkspaceId: fallbackWorkspaceId,
          fallbackEntityId: fallbackEntityId,
        );
      default:
        throw FormatException('Unsupported outbound sync entity type: $entityType');
    }
  }

  /// Applies pulled server entities to encrypted Hive boxes only after validating
  /// and converting each entity into local camelCase + `schemaVersion: 1` JSON.
  static Future<void> applyPulledEntities({
    required String entityType,
    required List<Map<String, dynamic>> entities,
    required Map<String, Box<String>> boxesByCanonicalType,
    CorruptRecordCallback? onError,
  }) async {
    final canonical = canonicalEntityType(entityType);
    if (canonical == null) {
      final err = FormatException(
        'Rejected unknown pulled entity type "$entityType".',
      );
      developer.log(
        err.message,
        name: 'UdharBook.Sync',
        error: err,
      );
      onError?.call(entityType, err, StackTrace.current);
      return;
    }

    final box = boxesByCanonicalType[canonical];
    if (box == null) {
      final err = StateError(
        'No Hive box registered for pulled entity type "$canonical".',
      );
      developer.log(
        err.message,
        name: 'UdharBook.Sync',
        error: err,
      );
      onError?.call(canonical, err, StackTrace.current);
      return;
    }

    if (canonical == 'recurring_bill') {
      await HiveRecurringBillRepository.applyPulledEntities(
        box,
        entities,
        onCorruptRecord: onError,
      );
      return;
    }

    for (final item in entities) {
      final id = item['id']?.toString().trim();
      if (id == null || id.isEmpty) {
        final err = FormatException('Pulled $canonical payload missing id.');
        developer.log(
          err.message,
          name: 'UdharBook.Sync',
          error: err,
        );
        onError?.call('<missing-id>', err, StackTrace.current);
        continue;
      }

      if (item['is_deleted'] == true) {
        await box.delete(id);
        continue;
      }

      try {
        final Map<String, dynamic> localJson = switch (canonical) {
          'person' => PersonSyncWireAdapter.wireToLocalJson(item),
          'transaction' => TransactionSyncWireAdapter.wireToLocalJson(item),
          'shared_expense' =>
            SharedExpenseSyncWireAdapter.wireToLocalJson(item),
          'workspace' => WorkspaceSyncWireAdapter.wireToLocalJson(item),
          'settlement' => SettlementSyncWireAdapter.wireToLocalJson(item),
          'reminder' => ReminderSyncWireAdapter.wireToLocalJson(item),
          'category_budget' => BudgetSyncWireAdapter.wireToLocalJson(item),
          _ => throw FormatException('Unsupported canonical type: $canonical'),
        };
        await box.put(id, jsonEncode(localJson));
      } catch (e, st) {
        developer.log(
          'Rejected corrupt pulled $canonical "$id": $e',
          name: 'UdharBook.Sync',
          error: e,
          stackTrace: st,
        );
        onError?.call(id, e, st);
      }
    }
  }
}
