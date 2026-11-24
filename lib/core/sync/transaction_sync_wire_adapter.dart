import '../domain/entities.dart';
import '../domain/money.dart';

/// Explicit conversion layer between local [LedgerTransaction] domain entities
/// (and local Hive storage JSON) and the backend sync wire payload schema.
///
/// Preserves the local Hive persistence schema while guaranteeing strict
/// compatibility with backend PostgreSQL columns, RLS, and validators.
class TransactionSyncWireAdapter {
  static const int minAmountPaisa = -99999999999;
  static const int maxAmountPaisa = 99999999999;
  static const String defaultCurrencyCode = 'PKR';

  static const Set<String> validTypes = {
    'income',
    'expense',
    'debtGiven',
    'debtReceived',
    'repaymentGiven',
    'repaymentReceived',
    'transfer',
    'sharedExpense',
    'rentPayment',
    'invoicePayment',
    'deposit',
    'refund',
    'adjustment',
  };

  static const Set<String> validStatuses = {
    'draft',
    'confirmed',
    'partiallySettled',
    'settled',
    'cancelled',
  };

  static const Set<String> validPaymentMethods = {
    'cash',
    'bankTransfer',
    'card',
    'mobileWallet',
    'cheque',
    'other',
    'unknown',
  };

  static const Set<String> validPartyRoles = {
    'payer',
    'recipient',
    'participant',
  };

  /// Checks whether a given map represents a backend wire payload
  /// rather than local Hive storage format.
  static bool isWirePayload(Map<String, dynamic> data) {
    if (data.containsKey('amount_paisa') || data.containsKey('workspace_id')) {
      return true;
    }
    if (data.containsKey('schemaVersion') || (data['amount'] is Map)) {
      return false;
    }
    return false;
  }

  /// Converts a local [LedgerTransaction] domain entity into the backend wire payload.
  ///
  /// Output format adheres to the backend wire schema:
  /// - `id`: String UUID
  /// - `workspace_id`: String UUID
  /// - `type`: String enum name
  /// - `description`: String (trimmed, 1..500 characters)
  /// - `amount_paisa`: int (non-zero 64-bit integer paisa within bounds)
  /// - `currency_code`: 'PKR'
  /// - `date`: ISO-8601 UTC date-time string
  /// - `payment_method`: String enum name or omitted
  /// - `status`: String enum name (defaults to 'confirmed')
  /// - `category`: String or omitted
  /// - `related_transaction_id`: String UUID or omitted
  /// - `notes`: String or omitted
  /// - `parties`: List of party maps with `person_id`, `role`, `amount_paisa`, `currency_code`
  static Map<String, dynamic> localToWire(
    LedgerTransaction transaction, {
    String? fallbackWorkspaceId,
  }) {
    final wsId = transaction.workspaceId ?? fallbackWorkspaceId;
    if (wsId == null || wsId.trim().isEmpty) {
      throw FormatException(
        'Transaction requires a valid workspaceId for sync wire format.',
      );
    }

    final trimmedDescription = transaction.description.trim();
    if (trimmedDescription.isEmpty) {
      throw FormatException('Transaction description cannot be empty.');
    }
    if (trimmedDescription.length > 500) {
      throw FormatException('Transaction description exceeds 500 characters.');
    }

    final paisa = transaction.amount.paisa;
    if (paisa == 0) {
      throw FormatException('Transaction amount cannot be zero.');
    }
    if (paisa < minAmountPaisa || paisa > maxAmountPaisa) {
      throw RangeError(
        'Transaction amount out of supported currency bounds: $paisa',
      );
    }

    final wire = <String, dynamic>{
      'id': transaction.id,
      'workspace_id': wsId.trim(),
      'type': transaction.type.name,
      'description': trimmedDescription,
      'amount_paisa': paisa,
      'currency_code': defaultCurrencyCode,
      'date': transaction.date.toUtc().toIso8601String(),
      'status': transaction.status.name,
    };

    if (transaction.paymentMethod != null) {
      wire['payment_method'] = transaction.paymentMethod!.name;
    }
    if (transaction.category != null &&
        transaction.category!.trim().isNotEmpty) {
      wire['category'] = transaction.category!.trim();
    }
    if (transaction.relatedTransactionId != null &&
        transaction.relatedTransactionId!.trim().isNotEmpty) {
      wire['related_transaction_id'] = transaction.relatedTransactionId!.trim();
    }
    if (transaction.notes != null && transaction.notes!.trim().isNotEmpty) {
      wire['notes'] = transaction.notes!.trim();
    }

    if (transaction.parties.isNotEmpty) {
      wire['parties'] = transaction.parties.map((p) {
        final partyMap = <String, dynamic>{
          'person_id': p.personId,
          'role': p.role.name,
          'currency_code': defaultCurrencyCode,
        };
        if (p.amount != null) {
          if (p.amount!.paisa < 0) {
            throw FormatException('Party amount_paisa cannot be negative.');
          }
          partyMap['amount_paisa'] = p.amount!.paisa;
        }
        return partyMap;
      }).toList();
    }

    return wire;
  }

  /// Normalizes an outbound mutation payload map (local format or raw wire format)
  /// into the backend wire schema.
  static Map<String, dynamic> normalizeOutbound(
    Map<String, dynamic> payload, {
    String? fallbackWorkspaceId,
    String? fallbackEntityId,
    DateTime? fallbackTimestamp,
  }) {
    if (payload['is_deleted'] == true || payload['action'] == 'delete') {
      return {
        'id': payload['id']?.toString().trim() ??
            payload['entity_id']?.toString().trim() ??
            fallbackEntityId,
        'is_deleted': true,
      };
    }

    // 1. Resolve ID
    final id = payload['id']?.toString().trim() ??
        payload['entity_id']?.toString().trim() ??
        fallbackEntityId;

    // 2. Resolve Workspace ID
    final wsId = payload['workspace_id']?.toString().trim() ??
        payload['workspaceId']?.toString().trim() ??
        fallbackWorkspaceId;

    // 3. Resolve Amount Paisa
    final amountPaisa = payload['amount_paisa'] ??
        (payload['amount'] is Map
            ? (payload['amount'] as Map)['amountInPaisa']
            : null);

    // 4. Resolve Type
    final type = payload['type']?.toString().trim() ?? 'expense';

    // 5. Resolve Description
    final description =
        payload['description']?.toString().trim() ?? 'Transaction';

    // 6. Resolve Date
    final dateRaw = payload['date']?.toString().trim();
    final parsedDate = dateRaw != null ? DateTime.tryParse(dateRaw) : null;
    final dateStr = (parsedDate != null)
        ? parsedDate.toUtc().toIso8601String()
        : (fallbackTimestamp?.toUtc().toIso8601String() ??
            DateTime.now().toUtc().toIso8601String());

    final normalized = <String, dynamic>{
      if (id != null) 'id': id,
      if (wsId != null) 'workspace_id': wsId,
      'type': type,
      'description': description,
      if (amountPaisa != null) 'amount_paisa': amountPaisa,
      'currency_code':
          payload['currency_code']?.toString() ?? defaultCurrencyCode,
      'date': dateStr,
      'status': payload['status']?.toString() ?? 'confirmed',
    };

    final paymentMethod =
        (payload['payment_method'] ?? payload['paymentMethod'])?.toString();
    if (paymentMethod != null && validPaymentMethods.contains(paymentMethod)) {
      normalized['payment_method'] = paymentMethod;
    }

    final category = payload['category']?.toString().trim();
    if (category != null && category.isNotEmpty) {
      normalized['category'] = category;
    }

    final relatedTxnId =
        (payload['related_transaction_id'] ?? payload['relatedTransactionId'])
            ?.toString()
            .trim();
    if (relatedTxnId != null && relatedTxnId.isNotEmpty) {
      normalized['related_transaction_id'] = relatedTxnId;
    }

    final notes = payload['notes']?.toString().trim();
    if (notes != null && notes.isNotEmpty) {
      normalized['notes'] = notes;
    }

    final partiesRaw = payload['parties'];
    if (partiesRaw is List && partiesRaw.isNotEmpty) {
      final parties = <Map<String, dynamic>>[];
      for (final p in partiesRaw) {
        if (p is Map) {
          final personId =
              (p['person_id'] ?? p['personId'])?.toString().trim();
          final role = p['role']?.toString().trim();
          if (personId != null &&
              personId.isNotEmpty &&
              role != null &&
              validPartyRoles.contains(role)) {
            final pMap = <String, dynamic>{
              'person_id': personId,
              'role': role,
              'currency_code': defaultCurrencyCode,
            };
            final pAmount = p['amount_paisa'] ??
                (p['amount'] is Map
                    ? (p['amount'] as Map)['amountInPaisa']
                    : null);
            if (pAmount != null && pAmount is int && pAmount >= 0) {
              pMap['amount_paisa'] = pAmount;
            }
            parties.add(pMap);
          }
        }
      }
      normalized['parties'] = parties;
    }

    return normalized;
  }

  /// Converts a backend wire payload into a local [LedgerTransaction] domain entity.
  ///
  /// Throws [FormatException] or [RangeError] if required fields are missing
  /// or invalid.
  static LedgerTransaction wireToLocal(
    Map<String, dynamic> wirePayload, {
    String? fallbackWorkspaceId,
  }) {
    // 1. ID
    final id = wirePayload['id']?.toString().trim();
    if (id == null || id.isEmpty) {
      throw FormatException('Missing or empty id in wire payload.');
    }

    // 2. Workspace ID
    final wsId = wirePayload['workspace_id']?.toString().trim() ??
        wirePayload['workspaceId']?.toString().trim() ??
        fallbackWorkspaceId;

    // 3. Description
    final description = wirePayload['description']?.toString().trim() ?? '';
    if (description.isEmpty) {
      throw FormatException('Missing or empty description in wire payload.');
    }
    if (description.length > 500) {
      throw FormatException('Description exceeds 500 characters.');
    }

    // 4. Amount Paisa
    final amountPaisaRaw = wirePayload['amount_paisa'] ??
        (wirePayload['amount'] is Map
            ? (wirePayload['amount'] as Map)['amountInPaisa']
            : null);
    if (amountPaisaRaw == null || amountPaisaRaw is! int) {
      throw FormatException(
        'Missing or invalid integer amount_paisa in wire payload.',
      );
    }
    if (amountPaisaRaw == 0) {
      throw FormatException('amount_paisa cannot be zero.');
    }
    if (amountPaisaRaw < minAmountPaisa || amountPaisaRaw > maxAmountPaisa) {
      throw RangeError(
        'amount_paisa $amountPaisaRaw is out of supported bounds.',
      );
    }
    final amount = Money.fromPaisa(amountPaisaRaw);

    // 5. Type
    final typeStr = wirePayload['type']?.toString();
    if (typeStr == null || !validTypes.contains(typeStr)) {
      throw FormatException('Invalid or missing transaction type: $typeStr.');
    }
    final type = TransactionType.values.byName(typeStr);

    // 6. Date
    final dateRaw = wirePayload['date']?.toString();
    if (dateRaw == null) {
      throw FormatException('Missing date in wire payload.');
    }
    final parsedDate = DateTime.tryParse(dateRaw);
    if (parsedDate == null) {
      throw FormatException('Invalid ISO-8601 date: $dateRaw.');
    }
    final date = parsedDate.toUtc();

    // 7. Status
    final statusStr = wirePayload['status']?.toString() ?? 'confirmed';
    final status = validStatuses.contains(statusStr)
        ? TransactionStatus.values.byName(statusStr)
        : TransactionStatus.confirmed;

    // 8. Payment Method
    final methodStr = (wirePayload['payment_method'] ??
            wirePayload['paymentMethod'])
        ?.toString();
    PaymentMethod? paymentMethod;
    if (methodStr != null && validPaymentMethods.contains(methodStr)) {
      paymentMethod = PaymentMethod.values.byName(methodStr);
    }

    // 9. Category, Notes, Related Transaction ID
    final category = wirePayload['category']?.toString().trim();
    final notes = wirePayload['notes']?.toString().trim();
    final relatedTxnIdRaw = (wirePayload['related_transaction_id'] ??
            wirePayload['relatedTransactionId'])
        ?.toString()
        .trim();
    final relatedTransactionId =
        (relatedTxnIdRaw != null && relatedTxnIdRaw.isNotEmpty)
            ? relatedTxnIdRaw
            : null;

    // 10. Audit metadata
    final createdBy = wirePayload['created_by']?.toString() ??
        wirePayload['createdBy']?.toString() ??
        'server-sync';
    final createdAtRaw = wirePayload['created_at']?.toString();
    final createdAt = createdAtRaw != null
        ? (DateTime.tryParse(createdAtRaw)?.toUtc() ?? date)
        : date;
    final updatedAtRaw = wirePayload['updated_at']?.toString();
    final updatedAt = updatedAtRaw != null
        ? (DateTime.tryParse(updatedAtRaw)?.toUtc() ?? createdAt)
        : createdAt;

    // 11. Parties
    final partiesList = <TransactionParty>[];
    final partiesRaw = wirePayload['parties'];
    if (partiesRaw is List) {
      for (final p in partiesRaw) {
        if (p is Map) {
          final personId =
              (p['person_id'] ?? p['personId'])?.toString().trim();
          if (personId == null || personId.isEmpty) {
            throw FormatException('Party missing person_id.');
          }
          final roleStr = p['role']?.toString();
          if (roleStr == null || !validPartyRoles.contains(roleStr)) {
            throw FormatException('Party missing or invalid role: $roleStr.');
          }
          final role = PartyRole.values.byName(roleStr);

          Money? partyAmount;
          final pAmountPaisa = p['amount_paisa'];
          if (pAmountPaisa != null) {
            if (pAmountPaisa is! int || pAmountPaisa < 0) {
              throw FormatException(
                'Party amount_paisa must be a non-negative integer.',
              );
            }
            partyAmount = Money.fromPaisa(pAmountPaisa);
          } else if (p['amount'] is Map) {
            final pPaisa = (p['amount'] as Map)['amountInPaisa'];
            if (pPaisa is int && pPaisa >= 0) {
              partyAmount = Money.fromPaisa(pPaisa);
            }
          }
          partiesList.add(
            TransactionParty(
              personId: personId,
              role: role,
              amount: partyAmount,
            ),
          );
        }
      }
    }

    final isDemo =
        wirePayload['is_demo'] == true || wirePayload['isDemo'] == true;

    return LedgerTransaction(
      id: id,
      workspaceId: wsId,
      type: type,
      description: description,
      amount: amount,
      date: date,
      paymentMethod: paymentMethod,
      status: status,
      category: category,
      createdBy: createdBy,
      createdAt: createdAt,
      updatedAt: updatedAt,
      parties: partiesList,
      relatedTransactionId: relatedTransactionId,
      notes: notes,
      isDemo: isDemo,
    );
  }

  /// Converts a backend wire payload to a local [LedgerTransaction], returning
  /// `null` if the payload is malformed or invalid.
  static LedgerTransaction? tryWireToLocal(
    Map<String, dynamic> wirePayload, {
    String? fallbackWorkspaceId,
  }) {
    try {
      return wireToLocal(wirePayload, fallbackWorkspaceId: fallbackWorkspaceId);
    } catch (_) {
      return null;
    }
  }

  /// Converts a backend wire payload directly into the local Hive JSON persistence format:
  /// - `schemaVersion`: 1
  /// - `amount`: `{'amountInPaisa': ..., 'currencyCode': 'PKR', 'schemaVersion': 1}`
  /// - `workspaceId`: camelCase
  /// - `parties`: nested `personId` and `amount` map
  static Map<String, dynamic> wireToLocalJson(
    Map<String, dynamic> wirePayload, {
    String? fallbackWorkspaceId,
  }) {
    final transaction =
        wireToLocal(wirePayload, fallbackWorkspaceId: fallbackWorkspaceId);
    return transaction.toJson();
  }

  /// Converts a backend wire payload into local Hive JSON persistence format,
  /// returning `null` if the payload is malformed or invalid.
  static Map<String, dynamic>? tryWireToLocalJson(
    Map<String, dynamic> wirePayload, {
    String? fallbackWorkspaceId,
  }) {
    try {
      final transaction =
          wireToLocal(wirePayload, fallbackWorkspaceId: fallbackWorkspaceId);
      return transaction.toJson();
    } catch (_) {
      return null;
    }
  }
}
