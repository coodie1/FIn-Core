import 'package:hive/hive.dart';
import 'sync_models.dart';

abstract class ISyncQueue {
  Future<void> enqueue(PendingSyncOperation op);
  Future<List<PendingSyncOperation>> peekBatch({int limit = 50, String? workspaceId});
  Future<void> dequeue(List<String> operationIds);
  Future<void> incrementRetry(String operationId);
  Future<int> count({String? workspaceId});
  Future<void> clear();
}

class HiveSyncQueue implements ISyncQueue {
  final Box<String> box;

  HiveSyncQueue(this.box);

  @override
  Future<void> enqueue(PendingSyncOperation op) async {
    await box.put(op.id, op.serialize());
  }

  @override
  Future<List<PendingSyncOperation>> peekBatch({int limit = 50, String? workspaceId}) async {
    final ops = <PendingSyncOperation>[];

    for (final raw in box.values) {
      final op = PendingSyncOperation.deserialize(raw);
      if (workspaceId == null || op.workspaceId == workspaceId) {
        ops.add(op);
        if (ops.length >= limit) break;
      }
    }

    // FIFO: sort by creation time
    ops.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return ops;
  }

  @override
  Future<void> dequeue(List<String> operationIds) async {
    await box.deleteAll(operationIds);
  }

  @override
  Future<void> incrementRetry(String operationId) async {
    final raw = box.get(operationId);
    if (raw != null) {
      final op = PendingSyncOperation.deserialize(raw);
      final updated = op.copyWith(retryCount: op.retryCount + 1);
      await box.put(operationId, updated.serialize());
    }
  }

  @override
  Future<int> count({String? workspaceId}) async {
    if (workspaceId == null) return box.length;
    int c = 0;
    for (final raw in box.values) {
      final op = PendingSyncOperation.deserialize(raw);
      if (op.workspaceId == workspaceId) c++;
    }
    return c;
  }

  @override
  Future<void> clear() async {
    await box.clear();
  }
}

class InMemorySyncQueue implements ISyncQueue {
  final Map<String, PendingSyncOperation> _items = {};

  @override
  Future<void> enqueue(PendingSyncOperation op) async {
    _items[op.id] = op;
  }

  @override
  Future<List<PendingSyncOperation>> peekBatch({int limit = 50, String? workspaceId}) async {
    final ops = _items.values.where((op) => workspaceId == null || op.workspaceId == workspaceId).toList();
    ops.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return ops.take(limit).toList();
  }

  @override
  Future<void> dequeue(List<String> operationIds) async {
    for (final id in operationIds) {
      _items.remove(id);
    }
  }

  @override
  Future<void> incrementRetry(String operationId) async {
    final op = _items[operationId];
    if (op != null) {
      _items[operationId] = op.copyWith(retryCount: op.retryCount + 1);
    }
  }

  @override
  Future<int> count({String? workspaceId}) async {
    if (workspaceId == null) return _items.length;
    return _items.values.where((op) => op.workspaceId == workspaceId).length;
  }

  @override
  Future<void> clear() async {
    _items.clear();
  }
}
