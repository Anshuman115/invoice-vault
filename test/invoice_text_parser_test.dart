import 'package:flutter_test/flutter_test.dart';
import 'package:invoice_vault/expenses/invoice_extraction.dart';
import 'package:invoice_vault/services/invoice_text_parser.dart';

void main() {
  const parser = InvoiceTextParser();
  final now = DateTime(2026, 7, 31);

  test('extracts labelled invoice date, grand total, and invoice number', () {
    final result = parser.parse(
      '''
Zepto Marketplace Private Limited
Invoice Number: ZEP-2026/12345
Invoice Date: 28/07/2026
Subtotal Rs. 780.00
Discount Rs. 30.00
Grand Total ₹750.00
''',
      source: InvoiceExtractionSource.embeddedPdfText,
      now: now,
    );

    expect(result.purchaseDate?.value, DateTime(2026, 7, 28));
    expect(result.totalAmount?.value, 750);
    expect(result.invoiceNumber?.value, 'ZEP-2026/12345');
    expect(result.totalAmount?.needsReview, isFalse);
  });

  test('prefers invoice date and amount payable over unrelated values', () {
    final result = parser.parse(
      '''
Order Date 25 Jul 2026
Invoice Date: 26 Jul 2026
Due Date: 10 Aug 2026
Tax total ₹54.00
Amount payable
₹1,249.50
''',
      source: InvoiceExtractionSource.onDeviceOcr,
      now: now,
    );

    expect(result.purchaseDate?.value, DateTime(2026, 7, 26));
    expect(result.totalAmount?.value, 1249.50);
  });

  test('marks an unlabelled currency amount as needing review', () {
    final result = parser.parse(
      'Restaurant receipt\n₹425.00\nThank you',
      source: InvoiceExtractionSource.onDeviceOcr,
      now: now,
    );

    expect(result.totalAmount?.value, 425);
    expect(result.totalAmount?.needsReview, isTrue);
  });

  test('does not treat Tax Invoice as an invoice number', () {
    final result = parser.parse(
      'Tax Invoice\nInvoice Date 31-07-2026\nTotal ₹99',
      source: InvoiceExtractionSource.embeddedPdfText,
      now: now,
    );

    expect(result.invoiceNumber, isNull);
    expect(result.purchaseDate?.value, DateTime(2026, 7, 31));
  });

  test('does not use a following due date as a missing invoice date', () {
    final result = parser.parse(
      'Invoice Date:\nDue Date: 10/08/2026\nGrand Total ₹500',
      source: InvoiceExtractionSource.embeddedPdfText,
      now: now,
    );

    expect(result.purchaseDate, isNull);
    expect(result.totalAmount?.value, 500);
  });

  test('handles common marketplace amount labels and comma grouping', () {
    final result = parser.parse(
      'Amazon Tax Invoice\nOrder Date: July 30, 2026\nOrder Total: INR 2,499.00',
      source: InvoiceExtractionSource.embeddedPdfText,
      now: now,
    );

    expect(result.purchaseDate?.value, DateTime(2026, 7, 30));
    expect(result.totalAmount?.value, 2499);
  });
}
