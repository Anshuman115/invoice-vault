import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:intl/intl.dart';

import 'models.dart';

class ExpenseIdentity {
  ExpenseIdentity({
    required this.id,
    required this.merchant,
    required this.purchaseDate,
    required this.totalAmount,
    this.invoiceNumber,
    Iterable<String> attachmentHashes = const [],
    String? fingerprint,
  }) : attachmentHashes = Set.unmodifiable(attachmentHashes),
       fingerprint =
           fingerprint ??
           fingerprintFor(
             merchant: merchant,
             date: purchaseDate,
             amount: totalAmount,
             invoiceNumber: invoiceNumber,
           );

  factory ExpenseIdentity.fromExpense(Expense expense) => ExpenseIdentity(
    id: expense.id,
    merchant: expense.merchant,
    purchaseDate: expense.purchaseDate,
    totalAmount: expense.totalAmount,
    invoiceNumber: expense.invoiceNumber,
    attachmentHashes: expense.attachments.map((item) => item.sha256),
    fingerprint: expense.duplicateFingerprint,
  );

  final String id;
  final String merchant;
  final DateTime purchaseDate;
  final double totalAmount;
  final String? invoiceNumber;
  final Set<String> attachmentHashes;
  final String fingerprint;

  bool matches(Expense existing) {
    if (existing.id == id) return false;
    if (existing.attachments.any(
      (item) => attachmentHashes.contains(item.sha256),
    )) {
      return true;
    }
    final sameMerchant = _text(existing.merchant) == _text(merchant);
    final existingInvoice = _invoice(existing.invoiceNumber);
    final sameInvoice =
        existingInvoice.isNotEmpty &&
        existingInvoice == _invoice(invoiceNumber);
    final sameDay =
        existing.purchaseDate.year == purchaseDate.year &&
        existing.purchaseDate.month == purchaseDate.month &&
        existing.purchaseDate.day == purchaseDate.day;
    final sameTotal = (existing.totalAmount - totalAmount).abs() < 0.01;
    return (sameMerchant && (sameInvoice || (sameDay && sameTotal))) ||
        (fingerprint.isNotEmpty &&
            existing.duplicateFingerprint == fingerprint);
  }

  static String fingerprintFor({
    required String merchant,
    required DateTime date,
    required double amount,
    String? invoiceNumber,
  }) {
    final normalized = [
      _text(merchant),
      DateFormat('yyyy-MM-dd').format(date),
      amount.toStringAsFixed(2),
      (invoiceNumber ?? '').trim().toLowerCase(),
    ].join('|');
    return sha256.convert(utf8.encode(normalized)).toString();
  }

  static String _text(String value) =>
      value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  static String _invoice(String? value) =>
      (value ?? '').toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
}
