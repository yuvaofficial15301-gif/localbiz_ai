import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/money.dart';
import '../../shared/models/models.dart';
import '../../shared/widgets/widgets.dart';
import '../billing/billing_service.dart';
import '../billing/receipt_screen.dart';

final _totalsProvider = FutureProvider.autoDispose<BillTotals>((ref) async {
  ref.watch(refreshProvider);
  final d = ref.watch(billDraftProvider);
  final s = ref.read(authProvider).session!;
  return ref.read(svcProvider).billing.preview(s, d);
});

class BillingScreen extends ConsumerWidget {
  const BillingScreen({super.key});

  Future<void> _addProduct(BuildContext context, WidgetRef ref) async {
    final s = sess(ref);
    final prods = await ref.read(svcProvider).products.list(s, filter: 'active');
    if (!context.mounted) return;
    final chosen = await showModalBottomSheet<Product>(
      context: context,
      isScrollControlled: true,
      builder: (c) => _ProductPicker(products: prods),
    );
    if (chosen == null || !context.mounted) return;
    if (chosen.retail == null) {
      toast(context, '${chosen.name} has no retail price. Set it first.', error: true);
      return;
    }
    final txt = await askText(context, '${chosen.name} — quantity',
        label: 'Quantity (${chosen.unit})', initial: '1', numeric: true);
    if (txt == null) return;
    final q = Qty.parse(txt);
    if (q == null || q <= 0) {
      if (context.mounted) toast(context, 'Enter a valid quantity', error: true);
      return;
    }
    final d = ref.read(billDraftProvider);
    ref.read(billDraftProvider.notifier).set(
        d.addLine(BillLine(chosen.id, chosen.name, q, chosen.unit)));
  }

  Future<void> _discount(BuildContext context, WidgetRef ref) async {
    final ctl = TextEditingController();
    var percent = false;
    final r = await showDialog<(bool, String)>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setSt) => AlertDialog(
          title: const Text('Discount'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SegmentedButton<bool>(
                segments: [
                  ButtonSegment(value: false, label: Text('Amount (${Money.symbol})')),
                  const ButtonSegment(value: true, label: Text('Percent (%)')),
                ],
                selected: {percent},
                onSelectionChanged: (v) => setSt(() => percent = v.first),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: ctl,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                decoration: InputDecoration(labelText: percent ? 'Percent' : 'Amount'),
                onSubmitted: (v) => Navigator.pop(c, (percent, v)),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
            TextButton(
                onPressed: () => Navigator.pop(c, (percent, ctl.text)),
                child: const Text('Apply')),
          ],
        ),
      ),
    );
    if (r == null || r.$2.trim().isEmpty) return;
    final d = ref.read(billDraftProvider);
    final v = Money.parse(r.$2.trim());
    if (v == null || (r.$1 && v > 10000)) {
      if (context.mounted) toast(context, 'Enter a valid number', error: true);
      return;
    }
    // percent is stored in basis points: 10.5% -> 1050
    ref.read(billDraftProvider.notifier).set(
        d.copyWith(discountMode: r.$1 ? 'percent' : 'amount', discountValue: v));
  }

  Future<void> _complete(BuildContext context, WidgetRef ref, BillTotals t) async {
    final ok = await askConfirm(context, 'Complete bill?',
        'Total ${Money.format(t.total)}. Stock will be reduced.');
    if (!ok) return;
    try {
      final bill = await ref
          .read(svcProvider)
          .billing
          .finalize(sess(ref), ref.read(billDraftProvider));
      ref.read(billDraftProvider.notifier).clear();
      ref.read(refreshProvider.notifier).state++;
      if (!context.mounted) return;
      Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => ReceiptScreen(billId: bill.id)));
    } on InsufficientStock catch (e) {
      if (context.mounted) {
        toast(context,
            'Not enough stock for ${e.product}. Available ${Qty.format(e.availableMilli)} ${e.unit}.',
            error: true);
      }
    } on AppError catch (e) {
      if (context.mounted) toast(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(authProvider).session!;
    final draft = ref.watch(billDraftProvider);
    final totals = ref.watch(_totalsProvider);
    final canBill = s.can(Perm.createBill);
    return Scaffold(
      appBar: AppBar(
        title: Text(tr(ref, 'nav_billing')),
        actions: [
          if (draft.lines.isNotEmpty)
            TextButton(
              onPressed: () async {
                if (await askConfirm(context, 'Clear bill?', 'Remove all items from this bill.',
                    danger: true, ok: 'Clear')) {
                  ref.read(billDraftProvider.notifier).clear();
                }
              },
              child: const Text('Clear'),
            ),
        ],
      ),
      body: !canBill
          ? const EmptyState('You do not have permission to create bills.')
          : Column(
              children: [
                Expanded(
                  child: draft.lines.isEmpty
                      ? Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const EmptyState(
                                'This bill is empty.\nAdd an item, or tell the assistant:\n"Rice 5 kilo add pannu"',
                                icon: Icons.receipt_long_outlined),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 48),
                              child: BigButton('Add item',
                                  icon: Icons.add, onPressed: () => _addProduct(context, ref)),
                            ),
                          ],
                        )
                      : totals.when(
                          loading: () => const Center(child: CircularProgressIndicator()),
                          error: (e, st) => ErrorState(e),
                          data: (t) => ListView(
                            padding: EdgeInsets.zero,
                            children: [
                              Container(
                                color: Colors.white,
                                child: Column(
                                  children: [
                                    for (var i = 0; i < t.lines.length; i++) ...[
                                      Padding(
                                        padding: const EdgeInsets.fromLTRB(16, 10, 6, 10),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Text(t.lines[i].name,
                                                      style: const TextStyle(
                                                          fontSize: 16, fontWeight: FontWeight.w600)),
                                                  const SizedBox(height: 2),
                                                  Text(
                                                      '${Qty.format(t.lines[i].qtyMilli)} ${t.lines[i].unit} × ${Money.format(t.lines[i].unitPrice)}',
                                                      style: AppText.tabular.copyWith(
                                                          fontSize: 13, color: AppColors.muted)),
                                                ],
                                              ),
                                            ),
                                            Text(Money.format(t.lines[i].lineTotal),
                                                style: AppText.tabular.copyWith(
                                                    fontSize: 16, fontWeight: FontWeight.w700)),
                                            IconButton(
                                              icon: const Icon(Icons.close, size: 20, color: AppColors.muted),
                                              onPressed: () => ref
                                                  .read(billDraftProvider.notifier)
                                                  .set(draft.removeAt(i)),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const Divider(height: 1, indent: 16),
                                    ],
                                    Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 8),
                                      child: Row(
                                        children: [
                                          TextButton.icon(
                                            onPressed: () => _addProduct(context, ref),
                                            icon: const Icon(Icons.add, size: 20),
                                            label: const Text('Add item'),
                                          ),
                                          const Spacer(),
                                          TextButton.icon(
                                            onPressed: () => _discount(context, ref),
                                            icon: const Icon(Icons.percent, size: 18),
                                            label: Text(t.discount > 0 ? 'Change discount' : 'Add discount'),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const Divider(height: 1),
                              Padding(
                                padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                                child: Column(
                                  children: [
                                    _sum('Subtotal', Money.format(t.subtotal)),
                                    if (t.discount > 0) _sum('Discount', '-${Money.format(t.discount)}'),
                                    if (t.tax > 0) _sum('Tax', Money.format(t.tax)),
                                  ],
                                ),
                              ),
                              const SectionTitle('PAYMENT'),
                              SizedBox(
                                height: 40,
                                child: ListView(
                                  scrollDirection: Axis.horizontal,
                                  padding: const EdgeInsets.symmetric(horizontal: 12),
                                  children: [
                                    for (final m in BillingService.paymentMethods)
                                      Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 4),
                                        child: ChoiceChip(
                                          label: Text(m.toUpperCase()),
                                          selected: draft.paymentMethod == m,
                                          onSelected: (_) => ref
                                              .read(billDraftProvider.notifier)
                                              .set(draft.copyWith(paymentMethod: m)),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 24),
                            ],
                          ),
                        ),
                ),
                if (draft.lines.isNotEmpty)
                  Container(
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      border: Border(top: BorderSide(color: AppColors.border)),
                    ),
                    child: SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(tr(ref, 'total'),
                                      style: const TextStyle(fontSize: 13, color: AppColors.muted)),
                                  Text(totals.hasValue ? Money.format(totals.value!.total) : '…',
                                      style: AppText.tabular.copyWith(
                                          fontSize: 26,
                                          fontWeight: FontWeight.w800,
                                          color: AppColors.primary)),
                                ],
                              ),
                            ),
                            SizedBox(
                              width: 190,
                              child: BigButton('Complete bill',
                                  icon: Icons.check_circle_outline,
                                  onPressed: !totals.hasValue
                                      ? null
                                      : () => _complete(context, ref, totals.value!)),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }

  Widget _sum(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(k, style: const TextStyle(fontSize: 15, color: AppColors.muted)),
            Text(v, style: AppText.tabular.copyWith(fontSize: 15, fontWeight: FontWeight.w600)),
          ],
        ),
      );
}

class _ProductPicker extends StatefulWidget {
  final List<Product> products;
  const _ProductPicker({required this.products});
  @override
  State<_ProductPicker> createState() => _ProductPickerState();
}

class _ProductPickerState extends State<_ProductPicker> {
  String _q = '';
  @override
  Widget build(BuildContext context) {
    final q = _q.toLowerCase();
    final list = widget.products
        .where((p) => q.isEmpty || p.name.toLowerCase().contains(q) || p.altNames.toLowerCase().contains(q))
        .toList();
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.8,
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                autofocus: true,
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search product'),
                onChanged: (v) => setState(() => _q = v),
              ),
            ),
            Expanded(
              child: list.isEmpty
                  ? const EmptyState('No matching product')
                  : ListView.builder(
                      itemCount: list.length,
                      itemBuilder: (c, i) => ListTile(
                        leading: InitialAvatar(list[i].name, size: 38),
                        title: Text(list[i].name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                        subtitle: Text(list[i].retail == null
                            ? 'No retail price'
                            : '${Money.format(list[i].retail!)} / ${list[i].unit}'),
                        trailing: Text('${Qty.format(list[i].stockMilli)} ${list[i].unit}'),
                        onTap: () => Navigator.pop(context, list[i]),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
