import 'package:intl/intl.dart';

bool isWholeRupeeAmount(double amount) =>
    amount.isFinite && amount == amount.truncateToDouble();

double claimAmountFromInvoice(double invoiceTotal) =>
    invoiceTotal.floorToDouble();

String editableClaimAmount(double amount) => amount.floor().toString();

String exactMoneyAmount(double amount) => isWholeRupeeAmount(amount)
    ? amount.toInt().toString()
    : amount.toStringAsFixed(2);

String formatRupees(double amount) => NumberFormat.currency(
  locale: 'en_IN',
  symbol: '₹',
  decimalDigits: isWholeRupeeAmount(amount) ? 0 : 2,
).format(amount);
