import '../../core/domain/money.dart';

class ParticipantSettlement {
  final String name;
  final Money fairShare;
  final Money amountPaid;
  final Money netBalance; // positive = gets back, negative = owes
  final bool isSelf;

  const ParticipantSettlement({
    required this.name,
    required this.fairShare,
    required this.amountPaid,
    required this.netBalance,
    this.isSelf = false,
  });

  bool get isOwed => netBalance.paisa > 0;
  bool get owes => netBalance.paisa < 0;
  bool get isSettled => netBalance.paisa == 0;
  Money get absoluteDifference => Money.fromPaisa(netBalance.paisa.abs());
}

class MultiPayerSplitResult {
  final Money totalAmount;
  final int participantCount;
  final List<ParticipantSettlement> participants;
  final List<String> transferInstructions;
  final Money userNetBalance;
  final Money remainingUnaccounted;

  const MultiPayerSplitResult({
    required this.totalAmount,
    required this.participantCount,
    required this.participants,
    required this.transferInstructions,
    required this.userNetBalance,
    required this.remainingUnaccounted,
  });

  bool get userNeedsToPay => userNetBalance.paisa < 0;
  bool get userIsOwed => userNetBalance.paisa > 0;
  Money get userAbsoluteBalance => Money.fromPaisa(userNetBalance.paisa.abs());
}

class MultiPayerSplit {
  final Money totalAmount;
  final Map<String, Money> contributions;
  final int? participantCount;
  final List<String> participantNames;
  final String title;

  MultiPayerSplit({
    required this.totalAmount,
    required this.contributions,
    this.participantCount,
    this.participantNames = const [],
    this.title = 'Dinner',
  });

  Money get totalPaid {
    return contributions.values.fold(
      Money.fromPaisa(0),
      (sum, m) => sum + m,
    );
  }

  Money get remainingUnaccounted {
    final diff = totalAmount.paisa - totalPaid.paisa;
    return diff > 0 ? Money.fromPaisa(diff) : Money.fromPaisa(0);
  }

  bool get isFullyPaid => totalPaid.paisa >= totalAmount.paisa;

  MultiPayerSplit copyWith({
    Money? totalAmount,
    Map<String, Money>? contributions,
    int? participantCount,
    List<String>? participantNames,
    String? title,
  }) {
    return MultiPayerSplit(
      totalAmount: totalAmount ?? this.totalAmount,
      contributions: contributions ?? this.contributions,
      participantCount: participantCount ?? this.participantCount,
      participantNames: participantNames ?? this.participantNames,
      title: title ?? this.title,
    );
  }

  MultiPayerSplitResult? calculateSettlement() {
    final count = participantCount ?? (participantNames.isNotEmpty ? participantNames.length : null);
    if (count == null || count < 2) return null;

    // Allocate fair shares with Largest Remainder Method
    final shares = totalAmount.allocate(List.filled(count, 1));

    // Construct participant list
    final distinctNames = <String>[];
    if (contributions.containsKey('You')) distinctNames.add('You');
    for (final name in contributions.keys) {
      if (name != 'You' && !distinctNames.contains(name)) distinctNames.add(name);
    }
    for (final name in participantNames) {
      if (!distinctNames.contains(name)) distinctNames.add(name);
    }
    while (distinctNames.length < count) {
      distinctNames.add('Person ${distinctNames.length + 1}');
    }

    final settlements = <ParticipantSettlement>[];
    for (var i = 0; i < count; i++) {
      final name = distinctNames[i];
      final paid = contributions[name] ?? Money.fromPaisa(0);
      final share = shares[i];
      final net = paid - share;
      settlements.add(ParticipantSettlement(
        name: name,
        fairShare: share,
        amountPaid: paid,
        netBalance: net,
        isSelf: name == 'You',
      ));
    }

    final userSettlement = settlements.firstWhere(
      (s) => s.isSelf,
      orElse: () => ParticipantSettlement(
        name: 'You',
        fairShare: shares.first,
        amountPaid: Money.fromPaisa(0),
        netBalance: -shares.first,
        isSelf: true,
      ),
    );

    // Compute direct transfer instructions
    final transfers = <String>[];
    final creditors = settlements.where((s) => s.netBalance.paisa > 0).toList();
    final debtors = settlements.where((s) => s.netBalance.paisa < 0).toList();

    for (final debtor in debtors) {
      final owedAmt = debtor.absoluteDifference;
      if (userSettlement.isOwed) {
        transfers.add('${debtor.name} needs to return ${owedAmt.formatted} to You');
      } else if (creditors.isNotEmpty) {
        final mainCreditor = creditors.first;
        transfers.add('${debtor.name} needs to pay ${owedAmt.formatted} to ${mainCreditor.name}');
      }
    }

    return MultiPayerSplitResult(
      totalAmount: totalAmount,
      participantCount: count,
      participants: settlements,
      transferInstructions: transfers,
      userNetBalance: userSettlement.netBalance,
      remainingUnaccounted: remainingUnaccounted,
    );
  }
}
