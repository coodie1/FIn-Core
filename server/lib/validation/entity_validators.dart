import 'validator.dart';

class EntityValidators {
  static const Set<String> allowedTransactionTypes = {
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

  static const Set<String> allowedTransactionStatuses = {
    'draft',
    'confirmed',
    'partiallySettled',
    'settled',
    'cancelled',
  };

  static const Set<String> allowedPaymentMethods = {
    'cash',
    'bankTransfer',
    'card',
    'mobileWallet',
    'cheque',
    'other',
    'unknown',
  };

  static const Set<String> allowedPartyRoles = {
    'payer',
    'recipient',
    'participant',
  };

  static const Set<String> allowedSplitMethods = {
    'equal',
    'unequal',
    'percentage',
    'custom',
  };

  static const Set<String> allowedBillCategories = {
    'rent',
    'electricity',
    'internet',
    'gas',
    'groceries',
    'cleaning',
    'water',
    'other',
  };

  static const Set<String> allowedBillFrequencies = {
    'monthly',
    'biweekly',
    'weekly',
  };

  static const Set<String> allowedReminderStatuses = {
    'scheduled',
    'due',
    'dispatched',
    'cancelled',
  };

  static const int maxAmountPaisa = 99999999999;
  static const int minAmountPaisa = -99999999999;

  static String? _asStringOrNull(Object? value) =>
      value is String ? value : null;

  /// Validate Person entity payload
  static ValidationResult validatePerson(Map<String, dynamic> data) {
    final result = ValidationResult();

    // ID
    final rawId = data['id'];
    final id = _asStringOrNull(rawId);
    if (!Validator.isValidUuid(id)) {
      result.addError('id', 'must be a valid UUID v4', rawId);
    }

    // Workspace ID
    final rawWorkspaceId = data['workspace_id'];
    final workspaceId = _asStringOrNull(rawWorkspaceId);
    if (!Validator.isValidUuid(workspaceId)) {
      result.addError('workspace_id', 'must be a valid UUID v4', rawWorkspaceId);
    }

    // Name
    final rawName = data['name'];
    final name = rawName is String ? rawName.trim() : '';
    if (name.isEmpty) {
      result.addError('name', 'cannot be empty', rawName);
    } else if (name.length > 200) {
      result.addError('name', 'max length is 200 characters', name.length);
    }

    // Email
    final rawEmail = data['email'];
    if (rawEmail != null) {
      if (rawEmail is! String) {
        result.addError('email', 'must be a string', rawEmail);
      } else if (rawEmail.trim().isNotEmpty && !Validator.isValidEmail(rawEmail)) {
        result.addError('email', 'must be a valid email address', rawEmail);
      }
    }

    // Phone
    final rawPhone = data['phone'];
    if (rawPhone != null) {
      if (rawPhone is! String) {
        result.addError('phone', 'must be a string', rawPhone);
      } else if (rawPhone.trim().isNotEmpty && !Validator.isValidPhone(rawPhone)) {
        result.addError('phone', 'must be a valid phone number (E.164)', rawPhone);
      }
    }

    return result;
  }

  /// Validate LedgerTransaction entity payload
  static ValidationResult validateTransaction(Map<String, dynamic> data) {
    final result = ValidationResult();

    // ID
    final rawId = data['id'];
    final id = _asStringOrNull(rawId);
    if (!Validator.isValidUuid(id)) {
      result.addError('id', 'must be a valid UUID v4', rawId);
    }

    // Workspace ID
    final rawWorkspaceId = data['workspace_id'];
    final workspaceId = _asStringOrNull(rawWorkspaceId);
    if (!Validator.isValidUuid(workspaceId)) {
      result.addError('workspace_id', 'must be a valid UUID v4', rawWorkspaceId);
    }

    // Description
    final rawDescription = data['description'];
    final description = rawDescription is String ? rawDescription.trim() : '';
    if (description.isEmpty) {
      result.addError('description', 'cannot be empty', rawDescription);
    } else if (description.length > 500) {
      result.addError(
        'description',
        'max length is 500 characters',
        description.length,
      );
    }

    // Amount Paisa (64-bit integer, non-zero)
    final amountPaisa = data['amount_paisa'];
    if (amountPaisa == null || amountPaisa is! int) {
      result.addError(
        'amount_paisa',
        'must be a valid integer paisa value',
        amountPaisa,
      );
    } else {
      if (amountPaisa == 0) {
        result.addError('amount_paisa', 'cannot be zero', amountPaisa);
      }
      if (amountPaisa > maxAmountPaisa || amountPaisa < minAmountPaisa) {
        result.addError(
          'amount_paisa',
          'out of allowed currency bounds',
          amountPaisa,
        );
      }
    }

    // Type
    final rawType = data['type'];
    final type = _asStringOrNull(rawType);
    if (type == null || !allowedTransactionTypes.contains(type)) {
      result.addError(
        'type',
        'must be one of: ${allowedTransactionTypes.join(", ")}',
        rawType,
      );
    }

    // Date
    final date = Validator.parseIsoDateTime(data['date']);
    if (date == null) {
      result.addError(
        'date',
        'must be a valid ISO-8601 date-time',
        data['date'],
      );
    }

    // Status
    final rawStatus = data['status'];
    if (rawStatus != null &&
        (rawStatus is! String || !allowedTransactionStatuses.contains(rawStatus))) {
      result.addError(
        'status',
        'must be one of: ${allowedTransactionStatuses.join(", ")}',
        rawStatus,
      );
    }

    // Payment Method
    final rawMethod = data['payment_method'];
    if (rawMethod != null &&
        (rawMethod is! String || !allowedPaymentMethods.contains(rawMethod))) {
      result.addError(
        'payment_method',
        'must be one of: ${allowedPaymentMethods.join(", ")}',
        rawMethod,
      );
    }

    // Parties (optional collection)
    final parties = data['parties'];
    if (parties != null) {
      if (parties is! List) {
        result.addError('parties', 'must be a list of party objects', parties);
      } else {
        for (int i = 0; i < parties.length; i++) {
          final p = parties[i];
          if (p is! Map) {
            result.addError('parties[$i]', 'must be an object', p);
            continue;
          }
          final rawPersonId = p['person_id'];
          final personId = _asStringOrNull(rawPersonId);
          if (!Validator.isValidUuid(personId)) {
            result.addError(
              'parties[$i].person_id',
              'must be a valid UUID v4',
              rawPersonId,
            );
          }
          final rawRole = p['role'];
          final role = _asStringOrNull(rawRole);
          if (role == null || !allowedPartyRoles.contains(role)) {
            result.addError(
              'parties[$i].role',
              'must be one of: ${allowedPartyRoles.join(", ")}',
              rawRole,
            );
          }
          final amountPaisa = p['amount_paisa'];
          if (amountPaisa != null && (amountPaisa is! int || amountPaisa < 0)) {
            result.addError(
              'parties[$i].amount_paisa',
              'must be a non-negative integer paisa',
              amountPaisa,
            );
          }
        }
      }
    }

    return result;
  }

  /// Validate SharedExpense payload with Largest Remainder sum verification
  static ValidationResult validateSharedExpense(Map<String, dynamic> data) {
    final result = ValidationResult();

    // ID
    final rawId = data['id'];
    final id = _asStringOrNull(rawId);
    if (!Validator.isValidUuid(id)) {
      result.addError('id', 'must be a valid UUID v4', rawId);
    }

    // Description
    final rawDescription = data['description'];
    final description = rawDescription is String ? rawDescription.trim() : '';
    if (description.isEmpty) {
      result.addError('description', 'cannot be empty', rawDescription);
    }

    // Total Paisa (> 0)
    final totalPaisa = data['total_paisa'];
    if (totalPaisa == null || totalPaisa is! int || totalPaisa <= 0) {
      result.addError(
        'total_paisa',
        'must be a positive integer paisa',
        totalPaisa,
      );
    }

    // Split Method
    final rawSplitMethod = data['split_method'];
    final splitMethod = _asStringOrNull(rawSplitMethod);
    if (splitMethod == null || !allowedSplitMethods.contains(splitMethod)) {
      result.addError(
        'split_method',
        'must be one of: ${allowedSplitMethods.join(", ")}',
        rawSplitMethod,
      );
    }

    // Date
    final date = Validator.parseIsoDateTime(data['date']);
    if (date == null) {
      result.addError(
        'date',
        'must be a valid ISO-8601 date-time',
        data['date'],
      );
    }

    // Participants & Sum Verification
    final participants = data['participants'];
    if (participants == null || participants is! List || participants.isEmpty) {
      result.addError(
        'participants',
        'at least one participant is required',
        participants,
      );
    } else if (totalPaisa is int && totalPaisa > 0) {
      int sumShares = 0;
      for (int i = 0; i < participants.length; i++) {
        final p = participants[i];
        if (p is Map) {
          final rawPersonId = p['person_id'];
          final personId = _asStringOrNull(rawPersonId);
          if (!Validator.isValidUuid(personId)) {
            result.addError(
              'participants[$i].person_id',
              'must be a valid UUID v4',
              rawPersonId,
            );
          }
          final share = p['assigned_share_paisa'];
          if (share == null || share is! int || share < 0) {
            result.addError(
              'participants[$i].assigned_share_paisa',
              'must be non-negative integer paisa',
              share,
            );
          } else {
            sumShares += share;
          }
        } else {
          result.addError('participants[$i]', 'must be an object', p);
        }
      }

      // Check sum of shares equals total down to exact single paisa
      if (sumShares != totalPaisa) {
        result.addError(
          'participants',
          'sum of assigned shares ($sumShares paisa) must equal total ($totalPaisa paisa)',
          sumShares,
        );
      }
    }

    return result;
  }

  /// Validate Settlement payload
  static ValidationResult validateSettlement(Map<String, dynamic> data) {
    final result = ValidationResult();

    final rawId = data['id'];
    final id = _asStringOrNull(rawId);
    if (!Validator.isValidUuid(id)) {
      result.addError('id', 'must be a valid UUID v4', rawId);
    }

    final rawFromPersonId = data['from_person_id'];
    final rawToPersonId = data['to_person_id'];
    final fromPersonId = _asStringOrNull(rawFromPersonId);
    final toPersonId = _asStringOrNull(rawToPersonId);

    if (!Validator.isValidUuid(fromPersonId)) {
      result.addError(
        'from_person_id',
        'must be a valid UUID v4',
        rawFromPersonId,
      );
    }
    if (!Validator.isValidUuid(toPersonId)) {
      result.addError('to_person_id', 'must be a valid UUID v4', rawToPersonId);
    }

    if (fromPersonId != null &&
        toPersonId != null &&
        fromPersonId == toPersonId) {
      result.addError(
        'to_person_id',
        'payer and recipient cannot be the same person',
        rawToPersonId,
      );
    }

    final amountPaisa = data['amount_paisa'];
    if (amountPaisa == null || amountPaisa is! int || amountPaisa <= 0) {
      result.addError(
        'amount_paisa',
        'must be a positive integer paisa value',
        amountPaisa,
      );
    }

    return result;
  }

  /// Validate CategoryBudget payload
  static ValidationResult validateCategoryBudget(Map<String, dynamic> data) {
    final result = ValidationResult();

    final rawId = data['id'];
    final id = _asStringOrNull(rawId);
    if (!Validator.isValidUuid(id)) {
      result.addError('id', 'must be a valid UUID v4', rawId);
    }

    final rawCategory = data['category'];
    final category = rawCategory is String ? rawCategory.trim() : '';
    if (category.isEmpty) {
      result.addError('category', 'cannot be empty', rawCategory);
    }

    final month = data['month'];
    if (month == null || month is! int || month < 1 || month > 12) {
      result.addError('month', 'must be an integer between 1 and 12', month);
    }

    final year = data['year'];
    if (year == null || year is! int || year < 2020 || year > 2100) {
      result.addError('year', 'must be an integer between 2020 and 2100', year);
    }

    final limitPaisa = data['limit_paisa'];
    if (limitPaisa == null || limitPaisa is! int || limitPaisa <= 0) {
      result.addError(
        'limit_paisa',
        'must be a positive integer paisa limit',
        limitPaisa,
      );
    }

    final alertThreshold = data['alert_threshold'];
    if (alertThreshold != null) {
      final numThreshold = alertThreshold is num
          ? alertThreshold.toDouble()
          : null;
      if (numThreshold == null || numThreshold < 0.0 || numThreshold > 1.0) {
        result.addError(
          'alert_threshold',
          'must be a float between 0.0 and 1.0',
          alertThreshold,
        );
      }
    }

    return result;
  }

  /// Validate RecurringBill payload
  static ValidationResult validateRecurringBill(Map<String, dynamic> data) {
    final result = ValidationResult();

    final rawId = data['id'];
    final id = rawId is String ? rawId : null;
    if (!Validator.isValidUuid(id)) {
      result.addError('id', 'must be a valid UUID v4', rawId);
    }

    if (data.containsKey('workspace_id') && data['workspace_id'] != null) {
      final rawWorkspaceId = data['workspace_id'];
      final workspaceId = rawWorkspaceId is String ? rawWorkspaceId : null;
      if (!Validator.isValidUuid(workspaceId)) {
        result.addError(
          'workspace_id',
          'must be a valid UUID v4',
          rawWorkspaceId,
        );
      }
    }

    final rawTitle = data['title'];
    if (rawTitle is! String || rawTitle.trim().isEmpty) {
      result.addError(
        'title',
        'must be a non-empty string',
        rawTitle,
      );
    }

    final rawCategory = data['category'];
    final category = rawCategory is String ? rawCategory : null;
    if (category == null || !allowedBillCategories.contains(category)) {
      result.addError(
        'category',
        'must be one of: ${allowedBillCategories.join(", ")}',
        rawCategory,
      );
    }

    final totalPaisa = data['total_paisa'];
    if (totalPaisa == null || totalPaisa is! int || totalPaisa <= 0) {
      result.addError(
        'total_paisa',
        'must be a positive integer paisa',
        totalPaisa,
      );
    } else if (totalPaisa > maxAmountPaisa) {
      result.addError(
        'total_paisa',
        'out of allowed currency bounds',
        totalPaisa,
      );
    }

    final dueDay = data['due_day'];
    if (dueDay == null || dueDay is! int || dueDay < 1 || dueDay > 31) {
      result.addError(
        'due_day',
        'must be an integer day between 1 and 31',
        dueDay,
      );
    }

    final rawFrequency = data['frequency'];
    if (rawFrequency != null &&
        (rawFrequency is! String || !allowedBillFrequencies.contains(rawFrequency))) {
      result.addError(
        'frequency',
        'must be one of: ${allowedBillFrequencies.join(", ")}',
        rawFrequency,
      );
    }

    final currencyCode = data['currency_code'];
    if (currencyCode != null &&
        (currencyCode is! String || currencyCode.trim() != 'PKR')) {
      result.addError(
        'currency_code',
        'must be PKR',
        currencyCode,
      );
    }

    if (data.containsKey('next_due_date') && data['next_due_date'] != null) {
      final nextDue = Validator.parseIsoDateTime(data['next_due_date']);
      if (nextDue == null) {
        result.addError(
          'next_due_date',
          'must be a valid ISO-8601 date',
          data['next_due_date'],
        );
      }
    }

    if (data.containsKey('notes') && data['notes'] != null && data['notes'] is! String) {
      result.addError('notes', 'must be a string', data['notes']);
    }

    if (data.containsKey('is_deleted') &&
        data['is_deleted'] != null &&
        data['is_deleted'] is! bool) {
      result.addError(
        'is_deleted',
        'must be a boolean',
        data['is_deleted'],
      );
    }

    final members = data['members'];
    if (members != null) {
      if (members is! List) {
        result.addError('members', 'must be a list of member objects', members);
      } else {
        final seenPersonIds = <String>{};
        for (int i = 0; i < members.length; i++) {
          final m = members[i];
          if (m is! Map) {
            result.addError('members[$i]', 'must be an object', m);
            continue;
          }
          final rawPersonId = m['person_id'];
          final personId = rawPersonId is String ? rawPersonId : null;
          if (!Validator.isValidUuid(personId)) {
            result.addError(
              'members[$i].person_id',
              'must be a valid UUID v4',
              rawPersonId,
            );
          } else if (!seenPersonIds.add(personId!.trim().toLowerCase())) {
            result.addError(
              'members[$i].person_id',
              'duplicate person_id in recurring bill members',
              rawPersonId,
            );
          }
          final sharePaisa = m['share_paisa'];
          if (sharePaisa == null ||
              sharePaisa is! int ||
              sharePaisa < 0 ||
              sharePaisa > maxAmountPaisa) {
            result.addError(
              'members[$i].share_paisa',
              'must be a non-negative integer paisa within bounds',
              sharePaisa,
            );
          }
          final mCurrency = m['currency_code'];
          if (mCurrency != null &&
              (mCurrency is! String || mCurrency.trim() != 'PKR')) {
            result.addError(
              'members[$i].currency_code',
              'must be PKR',
              mCurrency,
            );
          }
          final isPaid = m['is_paid'];
          if (isPaid != null && isPaid is! bool) {
            result.addError(
              'members[$i].is_paid',
              'must be a boolean',
              isPaid,
            );
          }
          final paidDate = m['paid_date'];
          if (paidDate != null && Validator.parseIsoDateTime(paidDate) == null) {
            result.addError(
              'members[$i].paid_date',
              'must be a valid ISO-8601 date-time',
              paidDate,
            );
          }
          final paymentMethod = m['payment_method'];
          if (paymentMethod != null &&
              (paymentMethod is! String ||
                  !allowedPaymentMethods.contains(paymentMethod))) {
            result.addError(
              'members[$i].payment_method',
              'must be one of: ${allowedPaymentMethods.join(", ")}',
              paymentMethod,
            );
          }
          final refNote = m['reference_note'];
          if (refNote != null && refNote is! String) {
            result.addError(
              'members[$i].reference_note',
              'must be a string',
              refNote,
            );
          }
        }
      }
    }

    return result;
  }

  /// Validate Reminder payload
  static ValidationResult validateReminder(Map<String, dynamic> data) {
    final result = ValidationResult();

    final rawId = data['id'];
    final id = _asStringOrNull(rawId);
    if (!Validator.isValidUuid(id)) {
      result.addError('id', 'must be a valid UUID v4', rawId);
    }

    final rawRecipientName = data['recipient_name'];
    final recipientName = rawRecipientName is String ? rawRecipientName.trim() : '';
    if (recipientName.isEmpty) {
      result.addError('recipient_name', 'cannot be empty', rawRecipientName);
    }

    final amountPaisa = data['amount_paisa'];
    if (amountPaisa == null || amountPaisa is! int || amountPaisa <= 0) {
      result.addError(
        'amount_paisa',
        'must be a positive integer paisa',
        amountPaisa,
      );
    }

    final scheduledDate = Validator.parseIsoDateTime(data['scheduled_date']);
    if (scheduledDate == null) {
      result.addError(
        'scheduled_date',
        'must be a valid ISO-8601 date-time',
        data['scheduled_date'],
      );
    }

    final rawStatus = data['status'];
    if (rawStatus != null &&
        (rawStatus is! String || !allowedReminderStatuses.contains(rawStatus))) {
      result.addError(
        'status',
        'must be one of: ${allowedReminderStatuses.join(", ")}',
        rawStatus,
      );
    }

    return result;
  }
}
