import '../../features/shared_expenses/shared_expense_models.dart';
import '../domain/entities.dart';
import '../domain/money.dart';

/// Explicit conversion layer between local [RecurringBill] domain entities
/// (and local Hive storage JSON) and the backend sync wire payload schema.
///
/// Preserves local Hive storage conventions while guaranteeing strict
/// compatibility with backend PostgreSQL tables (`recurring_bills`,
/// `recurring_bill_members`), validators, and conflict resolution.
class RecurringBillSyncWireAdapter {
  static const int minAmountPaisa = 1;
  static const int maxAmountPaisa = Money.maxPaisa;
  static const String defaultCurrencyCode = 'PKR';

  static final Set<String> validCategories =
      RecurringCategory.values.map((e) => e.name).toSet();

  static final Set<String> validFrequencies =
      RecurringFrequency.values.map((e) => e.name).toSet();

  static final Set<String> validPaymentMethods =
      PaymentMethod.values.map((e) => e.name).toSet();

  static final RegExp _dateOnlyPattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');
  static final RegExp _midnightPrefixPattern = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})(?:[T ]00:00:00(?:\.0+)?(?:Z|[+-]\d{2}:?\d{2})?)?$',
  );

  /// Checks whether [data] uses backend snake_case wire format rather than
  /// local Hive storage format.
  static bool isWirePayload(Map<String, dynamic> data) {
    if (data.containsKey('total_paisa') ||
        data.containsKey('due_day') ||
        data.containsKey('next_due_date') ||
        data.containsKey('workspace_id') ||
        data.containsKey('server_version')) {
      return true;
    }
    final members = data['members'];
    if (members is List) {
      for (final m in members) {
        if (m is Map &&
            (m.containsKey('person_id') ||
                m.containsKey('share_paisa') ||
                m.containsKey('is_paid') ||
                m.containsKey('paid_date') ||
                m.containsKey('payment_method') ||
                m.containsKey('reference_note'))) {
          return true;
        }
      }
    }
    if (data.containsKey('schemaVersion') || data['totalAmount'] is Map) {
      return false;
    }
    return false;
  }

  /// Checks whether [data] is already in canonical local Hive format.
  static bool isLocalPayload(Map<String, dynamic> data) {
    return !isWirePayload(data) &&
        data['schemaVersion'] == 1 &&
        data['totalAmount'] is Map;
  }

  /// Converts a local [RecurringBill] entity to backend wire format.
  static Map<String, dynamic> localToWire(
    RecurringBill bill, {
    String? fallbackWorkspaceId,
  }) {
    final id = bill.id.trim();
    if (id.isEmpty) {
      throw const FormatException('Recurring bill requires a non-empty id.');
    }

    final wsId = (bill.workspaceId ?? fallbackWorkspaceId)?.trim();
    if (wsId == null || wsId.isEmpty) {
      throw const FormatException(
        'Recurring bill requires a valid workspaceId for sync wire format.',
      );
    }

    final trimmedTitle = bill.title.trim();
    if (trimmedTitle.isEmpty) {
      throw const FormatException('Recurring bill title cannot be empty.');
    }

    final totalPaisa = bill.totalAmount.paisa;
    if (totalPaisa < minAmountPaisa) {
      throw const FormatException(
        'Recurring bill total_paisa must be positive.',
      );
    }
    if (totalPaisa > maxAmountPaisa) {
      throw RangeError(
        'Recurring bill total_paisa out of supported bounds: $totalPaisa',
      );
    }

    if (bill.dueDay < 1 || bill.dueDay > 31) {
      throw const FormatException(
        'Recurring bill due_day must be between 1 and 31.',
      );
    }

    final trimmedNotes = bill.notes?.trim();

    final seenPersonIds = <String>{};
    final wireMembers = bill.members.map((m) {
      final personId = m.personId.trim();
      if (personId.isEmpty) {
        throw const FormatException(
          'Recurring bill member person_id cannot be empty.',
        );
      }
      if (!seenPersonIds.add(personId.toLowerCase())) {
        throw FormatException(
          'Duplicate person_id in recurring bill members: $personId',
        );
      }
      final sharePaisa = m.shareAmount.paisa;
      if (sharePaisa < 0) {
        throw const FormatException(
          'Recurring bill member share_paisa cannot be negative.',
        );
      }
      if (sharePaisa > maxAmountPaisa) {
        throw RangeError(
          'Recurring bill member share_paisa out of supported bounds: $sharePaisa',
        );
      }
      final refNote = m.referenceNote?.trim();
      return <String, dynamic>{
        'person_id': personId,
        'share_paisa': sharePaisa,
        'currency_code': defaultCurrencyCode,
        'is_paid': m.isPaid,
        if (m.paidDate != null)
          'paid_date': m.paidDate!.toUtc().toIso8601String(),
        if (m.paymentMethod != null) 'payment_method': m.paymentMethod!.name,
        if (refNote != null && refNote.isNotEmpty) 'reference_note': refNote,
      };
    }).toList();

    return <String, dynamic>{
      'id': id,
      'workspace_id': wsId,
      'title': trimmedTitle,
      'category': bill.category.name,
      'total_paisa': totalPaisa,
      'currency_code': defaultCurrencyCode,
      'frequency': bill.frequency.name,
      'due_day': bill.dueDay,
      'next_due_date': _formatCalendarDate(bill.nextDueDate),
      'created_at': bill.createdAt.toUtc().toIso8601String(),
      'notes': (trimmedNotes != null && trimmedNotes.isNotEmpty)
          ? trimmedNotes
          : null,
      if (bill.isDemo) 'is_demo': true,
      'version': bill.version,
      'members': wireMembers,
    };
  }

  /// Normalizes an outbound queue snapshot (local Hive JSON, legacy local JSON,
  /// or already-wire JSON) into the backend wire schema.
  ///
  /// Idempotent when called on an already-normalized wire payload.
  static Map<String, dynamic> normalizeOutbound(
    Map<String, dynamic> payload, {
    String? fallbackWorkspaceId,
    String? fallbackEntityId,
    DateTime? fallbackTimestamp,
  }) {
    if (payload['is_deleted'] == true || payload['action'] == 'delete') {
      final rawId = (payload['id'] ?? payload['entity_id'])?.toString().trim();
      final resolvedId =
          (rawId != null && rawId.isNotEmpty) ? rawId : fallbackEntityId;
      return <String, dynamic>{
        if (resolvedId != null && resolvedId.isNotEmpty) 'id': resolvedId,
        'is_deleted': true,
      };
    }

    final rawId = (payload['id'] ?? payload['entity_id'])?.toString().trim();
    final id = (rawId != null && rawId.isNotEmpty) ? rawId : fallbackEntityId;

    final rawWsId =
        (payload['workspace_id'] ?? payload['workspaceId'])?.toString().trim();
    final wsId = (rawWsId != null && rawWsId.isNotEmpty)
        ? rawWsId
        : fallbackWorkspaceId?.trim();

    final title = payload['title']?.toString().trim();
    final category = payload['category']?.toString().trim();

    final dynamic totalPaisa;
    if (payload.containsKey('total_paisa')) {
      totalPaisa = payload['total_paisa'];
    } else if (payload['totalAmount'] is Map) {
      totalPaisa = (payload['totalAmount'] as Map)['amountInPaisa'];
    } else if (payload['totalAmount'] is int) {
      totalPaisa = payload['totalAmount'];
    } else {
      totalPaisa = null;
    }

    final rawCurrency = payload['currency_code'] ??
        (payload['totalAmount'] is Map
            ? (payload['totalAmount'] as Map)['currencyCode']
            : null) ??
        defaultCurrencyCode;
    final currencyCode = rawCurrency.toString().trim().isEmpty
        ? defaultCurrencyCode
        : rawCurrency.toString().trim();

    final rawFrequency = payload['frequency']?.toString().trim();
    final frequency =
        (rawFrequency != null && rawFrequency.isNotEmpty) ? rawFrequency : 'monthly';

    final dueDay = payload['due_day'] ?? payload['dueDay'];

    final nextDueRaw = payload['next_due_date'] ?? payload['nextDueDate'];
    final parsedNextDue = _parseCalendarDate(nextDueRaw);
    final nextDueValue =
        parsedNextDue != null ? _formatCalendarDate(parsedNextDue) : nextDueRaw;

    final parsedCreatedAt =
        _parseDate(payload['created_at'] ?? payload['createdAt']) ??
            fallbackTimestamp?.toUtc();

    final notesRaw = payload['notes']?.toString().trim();

    final normalized = <String, dynamic>{
      if (id != null && id.isNotEmpty) 'id': id,
      if (wsId != null && wsId.isNotEmpty) 'workspace_id': wsId,
      if (title != null && title.isNotEmpty) 'title': title,
      if (category != null && category.isNotEmpty) 'category': category,
      if (totalPaisa != null) 'total_paisa': totalPaisa,
      'currency_code': currencyCode,
      'frequency': frequency,
      if (dueDay != null) 'due_day': dueDay,
      if (nextDueValue != null) 'next_due_date': nextDueValue,
      if (parsedCreatedAt != null)
        'created_at': parsedCreatedAt.toIso8601String(),
      'notes': (notesRaw != null && notesRaw.isNotEmpty) ? notesRaw : null,
      if (payload['is_demo'] == true || payload['isDemo'] == true)
        'is_demo': true,
    };

    if (payload['version'] is int && (payload['version'] as int) >= 1) {
      normalized['version'] = payload['version'];
    }

    final rawMembers = payload['members'];
    if (rawMembers is List) {
      final normalizedMembers = <Map<String, dynamic>>[];
      for (final item in rawMembers) {
        if (item is! Map) continue;
        final m = Map<String, dynamic>.from(item);
        final rawPersonId =
            (m['person_id'] ?? m['personId'])?.toString().trim();
        final dynamic sharePaisa;
        if (m.containsKey('share_paisa')) {
          sharePaisa = m['share_paisa'];
        } else if (m['shareAmount'] is Map) {
          sharePaisa = (m['shareAmount'] as Map)['amountInPaisa'];
        } else if (m['shareAmount'] is int) {
          sharePaisa = m['shareAmount'];
        } else {
          sharePaisa = null;
        }
        final dynamic rawMCurrency = m.containsKey('currency_code')
            ? m['currency_code']
            : (m['shareAmount'] is Map
                ? (m['shareAmount'] as Map)['currencyCode']
                : null);
        final dynamic outMCurrency;
        if (rawMCurrency == null) {
          outMCurrency = defaultCurrencyCode;
        } else if (rawMCurrency is String) {
          outMCurrency = rawMCurrency.trim();
        } else {
          outMCurrency = rawMCurrency;
        }
        final rawIsPaid = m.containsKey('is_paid') ? m['is_paid'] : m['isPaid'];
        final isPaid = rawIsPaid == true;
        final paidDateRaw = m['paid_date'] ?? m['paidDate'];
        final parsedPaidDate = _parseDate(paidDateRaw);
        final methodRaw = (m['payment_method'] ?? m['paymentMethod'])
            ?.toString()
            .trim();
        final refRaw =
            (m['reference_note'] ?? m['referenceNote'])?.toString().trim();

        final outMember = <String, dynamic>{
          if (rawPersonId != null && rawPersonId.isNotEmpty)
            'person_id': rawPersonId,
          if (sharePaisa != null) 'share_paisa': sharePaisa,
          'currency_code': outMCurrency,
          'is_paid': isPaid,
        };
        if (parsedPaidDate != null) {
          outMember['paid_date'] = parsedPaidDate.toUtc().toIso8601String();
        }
        if (methodRaw != null && methodRaw.isNotEmpty) {
          outMember['payment_method'] = methodRaw;
        }
        if (refRaw != null && refRaw.isNotEmpty) {
          outMember['reference_note'] = refRaw;
        }
        normalizedMembers.add(outMember);
      }
      normalized['members'] = normalizedMembers;
    }

    return normalized;
  }

  /// Converts a backend wire payload (or canonical/legacy local payload without
  /// lossy double conversion) into a domain [RecurringBill].
  ///
  /// Throws [FormatException], [RangeError], or [ArgumentError] when required
  /// fields or monetary values are invalid.
  static RecurringBill wireToLocal(
    Map<String, dynamic> payload, {
    String? fallbackWorkspaceId,
  }) {
    final schemaVer = payload['schemaVersion'];
    if (schemaVer != null && schemaVer != 1) {
      throw FormatException('Unsupported recurring bill schemaVersion: $schemaVer');
    }

    // Fast path for canonical schemaVersion == 1 local Hive JSON without double conversion
    if (isLocalPayload(payload)) {
      final parsed = RecurringBill.fromJson(payload);
      final seenLocalPersons = <String>{};
      for (final m in parsed.members) {
        final pid = m.personId.trim().toLowerCase();
        if (pid.isEmpty) {
          throw const FormatException('Recurring bill member missing person_id.');
        }
        if (!seenLocalPersons.add(pid)) {
          throw FormatException(
            'Duplicate person_id in recurring bill members: ${m.personId}',
          );
        }
      }
      if ((parsed.workspaceId == null || parsed.workspaceId!.trim().isEmpty) &&
          fallbackWorkspaceId != null &&
          fallbackWorkspaceId.trim().isNotEmpty) {
        return RecurringBill(
          id: parsed.id,
          workspaceId: fallbackWorkspaceId.trim(),
          title: parsed.title,
          category: parsed.category,
          totalAmount: parsed.totalAmount,
          frequency: parsed.frequency,
          dueDay: parsed.dueDay,
          nextDueDate: parsed.nextDueDate,
          notes: parsed.notes,
          members: parsed.members,
          createdAt: parsed.createdAt,
          isDemo: parsed.isDemo,
          version: parsed.version,
          syncedVersion: parsed.syncedVersion,
        );
      }
      return parsed;
    }

    final isWire = isWirePayload(payload);

    // 1. ID
    final rawId = payload['id']?.toString().trim();
    if (rawId == null || rawId.isEmpty) {
      throw const FormatException('Missing or empty id in recurring bill payload.');
    }

    // 2. Workspace ID
    final rawWsId =
        (payload['workspace_id'] ?? payload['workspaceId'])?.toString().trim();
    final wsId = (rawWsId != null && rawWsId.isNotEmpty)
        ? rawWsId
        : (fallbackWorkspaceId != null && fallbackWorkspaceId.trim().isNotEmpty
            ? fallbackWorkspaceId.trim()
            : null);

    // 3. Title
    final title = payload['title']?.toString().trim() ?? '';
    if (title.isEmpty) {
      throw const FormatException('Missing or empty title in recurring bill payload.');
    }

    // 4. Category
    final catStr = payload['category']?.toString().trim();
    if (catStr == null || !validCategories.contains(catStr)) {
      throw FormatException('Invalid or missing recurring bill category: $catStr');
    }
    final category = RecurringCategory.values.byName(catStr);

    // 5. Currency + Total Paisa
    final rawCurrency = payload['currency_code'] ??
        (payload['totalAmount'] is Map
            ? (payload['totalAmount'] as Map)['currencyCode']
            : null) ??
        defaultCurrencyCode;
    final currencyCode = rawCurrency.toString().trim();
    if (currencyCode != defaultCurrencyCode) {
      throw FormatException('Unsupported recurring bill currency_code: $currencyCode');
    }

    final dynamic rawPaisa = payload.containsKey('total_paisa')
        ? payload['total_paisa']
        : (payload['totalAmount'] is Map
            ? (payload['totalAmount'] as Map)['amountInPaisa']
            : (!isWire && payload['totalAmount'] is int
                ? payload['totalAmount']
                : null));
    if (rawPaisa is! int) {
      throw FormatException(
        'Missing or non-integer total_paisa in recurring bill payload: $rawPaisa',
      );
    }
    if (rawPaisa < minAmountPaisa) {
      throw FormatException(
        'total_paisa must be positive in recurring bill payload: $rawPaisa',
      );
    }
    if (rawPaisa > maxAmountPaisa) {
      throw RangeError('total_paisa $rawPaisa is out of supported bounds.');
    }
    final totalAmount = Money.fromPaisa(rawPaisa);

    // 6. Frequency (legacy local payloads without frequency default to monthly)
    final rawFreq = payload['frequency']?.toString().trim();
    final RecurringFrequency frequency;
    if (rawFreq == null || rawFreq.isEmpty) {
      if (isWire) {
        throw const FormatException('Missing frequency in recurring bill wire payload.');
      }
      frequency = RecurringFrequency.monthly;
    } else if (!validFrequencies.contains(rawFreq)) {
      throw FormatException('Invalid recurring bill frequency: $rawFreq');
    } else {
      frequency = RecurringFrequency.values.byName(rawFreq);
    }

    // 7. Due day
    final rawDueDay =
        payload.containsKey('due_day') ? payload['due_day'] : payload['dueDay'];
    if (rawDueDay is! int || rawDueDay < 1 || rawDueDay > 31) {
      throw FormatException('Invalid due_day in recurring bill payload: $rawDueDay');
    }

    // 8. Next due date (calendar date, timezone-shift immune)
    final rawNextDue = payload.containsKey('next_due_date')
        ? payload['next_due_date']
        : payload['nextDueDate'];
    DateTime? nextDueDate = _parseCalendarDate(rawNextDue);
    if (nextDueDate == null) {
      if (rawNextDue != null || isWire) {
        throw FormatException(
          'Missing or invalid next_due_date in recurring bill payload: $rawNextDue',
        );
      }
      // Deliberate legacy-local fallback when nextDueDate omitted
      nextDueDate = DateTime.utc(
        DateTime.now().toUtc().year,
        DateTime.now().toUtc().month,
        rawDueDay.clamp(1, 28),
      );
    }

    // 9. Created date & Updated date
    final rawCreatedAt = payload['created_at'] ?? payload['createdAt'];
    DateTime? createdAt;
    if (rawCreatedAt != null) {
      createdAt = _parseDate(rawCreatedAt);
      if (createdAt == null) {
        throw FormatException('Invalid created_at in recurring bill payload: $rawCreatedAt');
      }
    } else {
      final rawUpdatedAt = payload['updated_at'] ?? payload['updatedAt'];
      createdAt = _parseDate(rawUpdatedAt) ?? nextDueDate;
    }

    // 10. Notes & Flags
    final rawNotes = payload['notes']?.toString().trim();
    final notes = (rawNotes != null && rawNotes.isNotEmpty) ? rawNotes : null;
    final isDemo = payload['is_demo'] == true || payload['isDemo'] == true;

    // 11. Version / Server Sync Tracking
    final rawVersion = payload['version'];
    final int version;
    if (rawVersion == null) {
      version = 1;
    } else if (rawVersion is int && rawVersion >= 1) {
      version = rawVersion;
    } else {
      throw FormatException('Invalid version in recurring bill payload: $rawVersion');
    }
    final int? syncedVersion;
    final rawSyncedVersion = payload['syncedVersion'];
    if (rawSyncedVersion is int && rawSyncedVersion >= 1) {
      syncedVersion = rawSyncedVersion;
    } else if (payload.containsKey('server_version') ||
        (isWire && payload.containsKey('version'))) {
      syncedVersion = version;
    } else {
      syncedVersion = null;
    }

    // 12. Members
    final membersList = <RecurringBillMember>[];
    final rawMembers = payload['members'];
    if (rawMembers != null) {
      if (rawMembers is! List) {
        throw const FormatException('Recurring bill members must be a List.');
      }
      final seenPersonIds = <String>{};
      for (final item in rawMembers) {
        if (item is! Map) {
          throw const FormatException('Each recurring bill member must be a Map.');
        }
        final m = Map<String, dynamic>.from(item);
        final personId =
            (m['person_id'] ?? m['personId'])?.toString().trim() ?? '';
        if (personId.isEmpty) {
          throw const FormatException('Recurring bill member missing person_id.');
        }
        if (!seenPersonIds.add(personId.toLowerCase())) {
          throw FormatException(
            'Duplicate person_id in recurring bill members: $personId',
          );
        }

        final dynamic rawMCurrency = m.containsKey('currency_code')
            ? m['currency_code']
            : (m['shareAmount'] is Map
                ? (m['shareAmount'] as Map)['currencyCode']
                : null);
        if (rawMCurrency != null && rawMCurrency is! String) {
          throw FormatException(
            'Non-string member currency_code in recurring bill: $rawMCurrency',
          );
        }
        final mCurrency = (rawMCurrency as String? ?? defaultCurrencyCode).trim();
        if (mCurrency != defaultCurrencyCode) {
          throw FormatException(
            'Unsupported member currency_code in recurring bill: $mCurrency',
          );
        }

        final dynamic rawShare = m.containsKey('share_paisa')
            ? m['share_paisa']
            : (m['shareAmount'] is Map
                ? (m['shareAmount'] as Map)['amountInPaisa']
                : (!isWire && m['shareAmount'] is int ? m['shareAmount'] : null));
        if (rawShare is! int || rawShare < 0 || rawShare > maxAmountPaisa) {
          throw FormatException(
            'Member share_paisa must be a non-negative integer within bounds: $rawShare',
          );
        }

        final dynamic rawIsPaid =
            m.containsKey('is_paid') ? m['is_paid'] : m['isPaid'];
        final bool isPaid;
        if (rawIsPaid == null) {
          isPaid = false;
        } else if (rawIsPaid is bool) {
          isPaid = rawIsPaid;
        } else {
          throw FormatException(
            'Member is_paid must be a boolean: $rawIsPaid',
          );
        }

        final rawPaidDate = m['paid_date'] ?? m['paidDate'];
        DateTime? paidDate;
        if (rawPaidDate != null && rawPaidDate.toString().trim().isNotEmpty) {
          paidDate = _parseDate(rawPaidDate);
          if (paidDate == null) {
            throw FormatException('Invalid member paid_date: $rawPaidDate');
          }
        }

        final rawMethod = (m['payment_method'] ?? m['paymentMethod'])
            ?.toString()
            .trim();
        PaymentMethod? paymentMethod;
        if (rawMethod != null && rawMethod.isNotEmpty) {
          if (!validPaymentMethods.contains(rawMethod)) {
            throw FormatException('Invalid member payment_method: $rawMethod');
          }
          paymentMethod = PaymentMethod.values.byName(rawMethod);
        }

        final rawRef =
            (m['reference_note'] ?? m['referenceNote'])?.toString().trim();
        final referenceNote =
            (rawRef != null && rawRef.isNotEmpty) ? rawRef : null;

        membersList.add(
          RecurringBillMember(
            personId: personId,
            shareAmount: Money.fromPaisa(rawShare),
            isPaid: isPaid,
            paidDate: paidDate,
            paymentMethod: paymentMethod,
            referenceNote: referenceNote,
          ),
        );
      }
    }

    return RecurringBill(
      id: rawId,
      workspaceId: wsId,
      title: title,
      category: category,
      totalAmount: totalAmount,
      frequency: frequency,
      dueDay: rawDueDay,
      nextDueDate: nextDueDate,
      notes: notes,
      members: membersList,
      createdAt: createdAt,
      isDemo: isDemo,
      version: version,
      syncedVersion: syncedVersion,
    );
  }

  /// Safely converts a wire/legacy/local payload to [RecurringBill], returning
  /// `null` if malformed or invalid.
  static RecurringBill? tryWireToLocal(
    Map<String, dynamic> payload, {
    String? fallbackWorkspaceId,
  }) {
    try {
      return wireToLocal(payload, fallbackWorkspaceId: fallbackWorkspaceId);
    } catch (_) {
      return null;
    }
  }

  /// Converts a backend wire payload (or legacy/local payload) into canonical
  /// local Hive JSON (`schemaVersion: 1`).
  static Map<String, dynamic> wireToLocalJson(
    Map<String, dynamic> payload, {
    String? fallbackWorkspaceId,
  }) {
    if (isLocalPayload(payload) &&
        (fallbackWorkspaceId == null ||
            (payload['workspaceId']?.toString().trim().isNotEmpty ?? false))) {
      // Validate canonical local JSON without double-converting valid fields
      return RecurringBill.fromJson(payload).toJson();
    }
    return wireToLocal(
      payload,
      fallbackWorkspaceId: fallbackWorkspaceId,
    ).toJson();
  }

  /// Safely converts a backend wire payload (or legacy/local payload) into
  /// canonical local Hive JSON, returning `null` on failure.
  static Map<String, dynamic>? tryWireToLocalJson(
    Map<String, dynamic> payload, {
    String? fallbackWorkspaceId,
  }) {
    try {
      return wireToLocalJson(
        payload,
        fallbackWorkspaceId: fallbackWorkspaceId,
      );
    } catch (_) {
      return null;
    }
  }

  static String _formatCalendarDate(DateTime d) {
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$y-$m-$day';
  }

  static DateTime? _parseCalendarDate(Object? raw) {
    if (raw == null) return null;
    if (raw is DateTime) {
      return DateTime.utc(raw.year, raw.month, raw.day);
    }
    final s = raw.toString().trim();
    if (s.isEmpty) return null;

    final prefix = _midnightPrefixPattern.firstMatch(s);
    if (prefix != null) {
      final year = int.parse(prefix.group(1)!);
      final month = int.parse(prefix.group(2)!);
      final day = int.parse(prefix.group(3)!);
      final dt = DateTime.utc(year, month, day);
      if (dt.year != year || dt.month != month || dt.day != day) {
        return null;
      }
      return dt;
    }

    final parsed = DateTime.tryParse(s);
    if (parsed == null) return null;
    // Recover pre-fix local midnight records serialized east/west of UTC
    if (parsed.isUtc &&
        (parsed.hour != 0 || parsed.minute != 0 || parsed.second != 0)) {
      final local = parsed.toLocal();
      if (local.hour == 0 &&
          local.minute == 0 &&
          local.second == 0 &&
          local.millisecond == 0 &&
          local.microsecond == 0) {
        return DateTime.utc(local.year, local.month, local.day);
      }
    }
    final utc = parsed.toUtc();
    return DateTime.utc(utc.year, utc.month, utc.day);
  }

  static DateTime? _parseDate(Object? raw) {
    if (raw == null) return null;
    if (raw is DateTime) return raw.toUtc();
    final s = raw.toString().trim();
    if (s.isEmpty) return null;
    final dateOnly = _dateOnlyPattern.firstMatch(s);
    if (dateOnly != null) {
      final year = int.parse(dateOnly.group(1)!);
      final month = int.parse(dateOnly.group(2)!);
      final day = int.parse(dateOnly.group(3)!);
      final dt = DateTime.utc(year, month, day);
      if (dt.year != year || dt.month != month || dt.day != day) {
        return null;
      }
      return dt;
    }
    return DateTime.tryParse(s)?.toUtc();
  }
}
