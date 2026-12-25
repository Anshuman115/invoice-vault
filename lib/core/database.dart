import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import 'backup_snapshot.dart';
import 'models.dart';

class VaultDatabase {
  VaultDatabase({
    FlutterSecureStorage? secureStorage,
    Future<Database> Function()? openConnection,
  }) : _secureStorage = secureStorage ?? const FlutterSecureStorage(),
       _openConnection = openConnection;

  final FlutterSecureStorage _secureStorage;
  final Future<Database> Function()? _openConnection;
  Database? _database;
  Future<Database>? _opening;

  Future<Database> get _connection async {
    if (_database != null) return _database!;
    final opening = _opening ??= Future.sync(_openConnection ?? _open);
    try {
      return _database = await opening;
    } catch (_) {
      if (identical(_opening, opening)) _opening = null;
      rethrow;
    }
  }

  Future<Database> _open() async {
    final support = await getApplicationSupportDirectory();
    final dbPath = p.join(support.path, 'invoice_vault.db');
    var key = await _secureStorage.read(key: 'invoice_vault_db_key');
    if (key == null) {
      final bytes = List<int>.generate(32, (_) => Random.secure().nextInt(256));
      key = base64UrlEncode(bytes);
      await _secureStorage.write(key: 'invoice_vault_db_key', value: key);
    }
    return openDatabase(
      dbPath,
      password: key,
      version: 3,
      onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 3) {
          await db.execute(
            'DROP INDEX IF EXISTS idx_submissions_tracking_reference',
          );
          await db.execute("UPDATE submissions SET status = 'submitted'");
          await db.execute('''
            UPDATE expenses
            SET status = 'submitted'
            WHERE id IN (SELECT expense_id FROM submission_expenses)
          ''');
          await db.execute('''
            UPDATE expenses
            SET status = CASE
              WHEN EXISTS (
                SELECT 1 FROM attachments
                WHERE attachments.expense_id = expenses.id
              ) THEN 'ready'
              ELSE 'missingProof'
            END
            WHERE status IN ('uploading', 'submissionUncertain', 'rejected')
              AND id NOT IN (SELECT expense_id FROM submission_expenses)
          ''');
        }
      },
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE benefits(
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            limit_amount REAL NOT NULL,
            period TEXT NOT NULL,
            fy_start TEXT NOT NULL,
            fy_end TEXT NOT NULL,
            deadline TEXT NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE expenses(
            id TEXT PRIMARY KEY,
            merchant TEXT NOT NULL,
            purchase_date TEXT NOT NULL,
            invoice_number TEXT,
            total_amount REAL NOT NULL,
            eligible_amount REAL NOT NULL,
            benefit_id TEXT NOT NULL,
            notes TEXT NOT NULL DEFAULT '',
            status TEXT NOT NULL,
            duplicate_fingerprint TEXT NOT NULL DEFAULT '',
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            FOREIGN KEY(benefit_id) REFERENCES benefits(id)
          )
        ''');
        await db.execute(
          'CREATE INDEX idx_expenses_date ON expenses(purchase_date)',
        );
        await db.execute(
          'CREATE INDEX idx_expenses_status ON expenses(status)',
        );
        await db.execute(
          'CREATE INDEX idx_expenses_fingerprint ON expenses(duplicate_fingerprint)',
        );
        await db.execute('''
          CREATE TABLE attachments(
            id TEXT PRIMARY KEY,
            expense_id TEXT NOT NULL,
            path TEXT NOT NULL,
            original_name TEXT NOT NULL,
            mime_type TEXT NOT NULL,
            sha256 TEXT NOT NULL,
            size_bytes INTEGER NOT NULL,
            FOREIGN KEY(expense_id) REFERENCES expenses(id) ON DELETE CASCADE
          )
        ''');
        await db.execute(
          'CREATE INDEX idx_attachments_hash ON attachments(sha256)',
        );
        await db.execute('''
          CREATE TABLE submissions(
            id TEXT PRIMARY KEY,
            requested_amount REAL NOT NULL,
            submitted_on TEXT NOT NULL,
            description TEXT NOT NULL DEFAULT '',
            status TEXT NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE submission_expenses(
            submission_id TEXT NOT NULL,
            expense_id TEXT NOT NULL,
            PRIMARY KEY(submission_id, expense_id),
            FOREIGN KEY(submission_id) REFERENCES submissions(id) ON DELETE CASCADE,
            FOREIGN KEY(expense_id) REFERENCES expenses(id) ON DELETE CASCADE
          )
        ''');
      },
    );
  }

  Future<List<Benefit>> getBenefits() async {
    final db = await _connection;
    return (await db.query(
      'benefits',
      orderBy: 'name',
    )).map(Benefit.fromMap).toList();
  }

  Future<void> saveBenefit(Benefit benefit) async {
    final db = await _connection;
    await db.transaction((txn) async {
      final updated = await txn.update(
        'benefits',
        benefit.toMap(),
        where: 'id = ?',
        whereArgs: [benefit.id],
      );
      if (updated == 0) await txn.insert('benefits', benefit.toMap());
    });
  }

  Future<void> deleteBenefit(String id) async {
    final db = await _connection;
    await db.delete('benefits', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<Expense>> getExpenses() async {
    final db = await _connection;
    final rows = await db.query(
      'expenses',
      orderBy: 'purchase_date DESC, created_at DESC',
    );
    final attachmentRows = await db.query('attachments');
    final attachments = attachmentRows.map(ReceiptAttachment.fromMap).toList();
    return rows
        .map(
          (row) => Expense.fromMap(
            row,
            attachments: attachments
                .where((item) => item.expenseId == row['id'])
                .toList(),
          ),
        )
        .toList();
  }

  Future<void> saveExpense(Expense expense) async {
    final db = await _connection;
    await db.transaction((txn) async {
      final updated = await txn.update(
        'expenses',
        expense.toMap(),
        where: 'id = ?',
        whereArgs: [expense.id],
      );
      if (updated == 0) await txn.insert('expenses', expense.toMap());
      await txn.delete(
        'attachments',
        where: 'expense_id = ?',
        whereArgs: [expense.id],
      );
      for (final attachment in expense.attachments) {
        await txn.insert('attachments', attachment.toMap());
      }
    });
  }

  Future<void> deleteExpense(String id) async {
    final db = await _connection;
    await db.delete('expenses', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<Submission>> getSubmissions() async {
    final db = await _connection;
    final rows = await db.query('submissions', orderBy: 'submitted_on DESC');
    final links = await db.query('submission_expenses');
    return rows
        .map(
          (row) => Submission.fromMap(
            row,
            links
                .where((link) => link['submission_id'] == row['id'])
                .map((link) => link['expense_id']! as String)
                .toList(),
          ),
        )
        .toList();
  }

  Future<void> saveSubmission(Submission submission) async {
    final db = await _connection;
    await db.transaction((txn) async {
      final previousLinks = await txn.query(
        'submission_expenses',
        columns: ['expense_id'],
        where: 'submission_id = ?',
        whereArgs: [submission.id],
      );
      final affectedExpenseIds = <String>{
        ...previousLinks.map((row) => row['expense_id']! as String),
        ...submission.expenseIds,
      };
      final updated = await txn.update(
        'submissions',
        submission.toMap(),
        where: 'id = ?',
        whereArgs: [submission.id],
      );
      if (updated == 0) await txn.insert('submissions', submission.toMap());
      await txn.delete(
        'submission_expenses',
        where: 'submission_id = ?',
        whereArgs: [submission.id],
      );
      for (final expenseId in submission.expenseIds) {
        await txn.insert('submission_expenses', {
          'submission_id': submission.id,
          'expense_id': expenseId,
        });
      }
      for (final expenseId in affectedExpenseIds) {
        await _syncExpenseStatus(txn, expenseId);
      }
    });
  }

  Future<void> deleteSubmission(Submission submission) async {
    final db = await _connection;
    await db.transaction((txn) async {
      final links = await txn.query(
        'submission_expenses',
        columns: ['expense_id'],
        where: 'submission_id = ?',
        whereArgs: [submission.id],
      );
      final affectedExpenseIds = <String>{
        ...submission.expenseIds,
        ...links.map((row) => row['expense_id']! as String),
      };
      await txn.delete(
        'submissions',
        where: 'id = ?',
        whereArgs: [submission.id],
      );
      for (final expenseId in affectedExpenseIds) {
        await _syncExpenseStatus(txn, expenseId);
      }
    });
  }

  Future<void> _syncExpenseStatus(Transaction txn, String expenseId) async {
    final submissionCount = Sqflite.firstIntValue(
      await txn.rawQuery(
        '''
        SELECT COUNT(*)
        FROM submission_expenses
        WHERE expense_id = ?
        ''',
        [expenseId],
      ),
    );
    ExpenseStatus status;
    if ((submissionCount ?? 0) > 0) {
      status = ExpenseStatus.submitted;
    } else {
      final attachments = Sqflite.firstIntValue(
        await txn.rawQuery(
          'SELECT COUNT(*) FROM attachments WHERE expense_id = ?',
          [expenseId],
        ),
      );
      status = (attachments ?? 0) > 0
          ? ExpenseStatus.ready
          : ExpenseStatus.missingProof;
    }
    await txn.update(
      'expenses',
      {'status': status.name, 'updated_at': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [expenseId],
    );
  }

  Future<BackupSnapshot> exportData() async {
    final db = await _connection;
    return db.transaction((txn) async {
      return BackupSnapshot.fromMap({
        'schemaVersion': BackupSnapshot.schemaVersion,
        'exportedAt': DateTime.now().toIso8601String(),
        'benefits': await txn.query('benefits'),
        'expenses': await txn.query('expenses'),
        'attachments': await txn.query('attachments'),
        'submissions': await txn.query('submissions'),
        'submissionExpenses': await txn.query('submission_expenses'),
      });
    });
  }

  Future<void> importData(
    BackupSnapshot snapshot,
    Map<String, String> restoredPaths,
  ) async {
    for (final attachment in snapshot.attachments) {
      if (!restoredPaths.containsKey(attachment.id)) {
        throw FormatException(
          'Receipt payload ${attachment.id} was not restored',
        );
      }
    }
    final db = await _connection;
    await db.transaction((txn) async {
      for (final table in [
        'submission_expenses',
        'submissions',
        'attachments',
        'expenses',
        'benefits',
      ]) {
        await txn.delete(table);
      }
      for (final benefit in snapshot.benefits) {
        await txn.insert('benefits', benefit.toMap());
      }
      for (final expense in snapshot.expenses) {
        await txn.insert('expenses', expense.toMap());
      }
      for (final attachment in snapshot.attachments) {
        await txn.insert('attachments', {
          ...attachment.toMap(),
          'path': restoredPaths[attachment.id]!,
        });
      }
      for (final submission in snapshot.submissions) {
        await txn.insert('submissions', submission.toMap());
        for (final expenseId in submission.expenseIds) {
          await txn.insert('submission_expenses', {
            'submission_id': submission.id,
            'expense_id': expenseId,
          });
        }
      }
    });
  }

  Future<void> close() async {
    try {
      final database = _database ?? await _opening;
      await database?.close();
    } finally {
      _database = null;
      _opening = null;
    }
  }
}
