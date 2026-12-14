import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/database/app_database.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/money.dart';
import '../../shared/models/models.dart';
import '../../shared/widgets/widgets.dart';
import '../assistant/assistant_screen.dart';
import '../products/product_form_screen.dart';

class DashData {
  final SalesSummary today;
  final bool showSales;
  final int productCount;
  final List<Product> low;
  final List<AuditRec> recent;
  const DashData(this.today, this.showSales, this.productCount, this.low, this.recent);
}

final dashProvider = FutureProvider.autoDispose<DashData>((ref) async {
  ref.watch(refreshProvider);
  final svc = ref.watch(svcProvider);
  final s = ref.read(authProvider).session!;
  final showSales = s.can(Perm.viewReports);
  final today = showSales ? await svc.reports.today(s) : const SalesSummary(0, 0);
  final count = await svc.products.count();
  final low = await svc.inventory.lowStock(s);
  final recent = await svc.audit.activityFeed();
  return DashData(today, showSales, count, low, recent);
});

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(profileProvider).valueOrNull;
    final session = ref.watch(authProvider).session;
    final dash = ref.watch(dashProvider);
    final online = ref.watch(onlineProvider).valueOrNull ?? false;
    final date = DateFormat('EEE, d MMM').format(DateTime.now());
    final hour = DateTime.now().hour;
    final greet = hour < 12 ? 'Good morning' : (hour < 17 ? 'Good afternoon' : 'Good evening');

    return SafeArea(
      child: RefreshIndicator(
        color: AppColors.primary,
        onRefresh: () async => ref.read(refreshProvider.notifier).state++,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            // ---- header
            Row(
              children: [
                const AppLogo(size: 44),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(profile?.shopName ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleLarge),
                      Text('$greet, ${session?.name ?? ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14, color: AppColors.muted)),
                    ],
                  ),
                ),
                Pill(tr(ref, online ? 'online' : 'offline'),
                    color: online ? AppColors.warning : AppColors.success),
              ],
            ),
            const SizedBox(height: 16),

            // ---- sales summary
            dash.when(
              loading: () => const SizedBox(
                  height: 140, child: Center(child: CircularProgressIndicator())),
              error: (e, st) => ErrorState(e),
              data: (d) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (d.showSales)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: AppColors.primary,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${tr(ref, 'today_sales')}  •  $date',
                              style: const TextStyle(color: Colors.white70, fontSize: 14)),
                          const SizedBox(height: 6),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(Money.format(d.today.total),
                                style: AppText.tabular.copyWith(
                                    color: Colors.white, fontSize: 38, fontWeight: FontWeight.w700)),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              _heroStat('${d.today.count}', tr(ref, 'bills')),
                              const SizedBox(width: 28),
                              _heroStat('${d.productCount}', tr(ref, 'nav_products')),
                              const SizedBox(width: 28),
                              _heroStat('${d.low.length}', tr(ref, 'low_stock')),
                            ],
                          ),
                        ],
                      ),
                    ),
                  if (d.productCount == 0) ...[
                    const SizedBox(height: 12),
                    AppCard(
                      color: AppColors.tint,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Get started',
                              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 4),
                          const Text(
                              'Add your products first. Then ask prices and make bills by voice.',
                              style: TextStyle(fontSize: 15, color: AppColors.muted)),
                          const SizedBox(height: 12),
                          BigButton('Add first product',
                              icon: Icons.add,
                              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                                  builder: (_) => const ProductFormScreen()))),
                        ],
                      ),
                    ),
                  ],

                  // ---- assistant
                  const SizedBox(height: 12),
                  AppCard(
                    padding: const EdgeInsets.fromLTRB(16, 20, 16, 14),
                    child: Column(
                      children: [
                        GestureDetector(
                          onTap: () => openAssistant(context, autoListen: true),
                          child: Container(
                            width: 96,
                            height: 96,
                            padding: const EdgeInsets.all(7),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: AppColors.secondary, width: 2),
                            ),
                            child: Container(
                              decoration: const BoxDecoration(
                                  color: AppColors.primary, shape: BoxShape.circle),
                              child: const Icon(Icons.mic, size: 44, color: Colors.white),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(tr(ref, 'talk_title'),
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.titleMedium),
                        const SizedBox(height: 2),
                        TextButton.icon(
                          onPressed: () => openAssistant(context),
                          icon: const Icon(Icons.keyboard_alt_outlined, size: 18),
                          label: const Text('Type instead'),
                        ),
                      ],
                    ),
                  ),

                  // ---- quick actions
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                          child: _action(Icons.receipt_long_outlined, 'New bill',
                              () => ref.read(tabProvider.notifier).state = 2)),
                      const SizedBox(width: 10),
                      Expanded(
                          child: _action(Icons.add_box_outlined, 'Add product', () {
                        Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) => const ProductFormScreen()));
                      })),
                      const SizedBox(width: 10),
                      Expanded(
                          child: _action(Icons.insights_outlined, 'Reports', () {
                        ref.read(historyTabProvider.notifier).state = 1;
                        ref.read(tabProvider.notifier).state = 3;
                      })),
                    ],
                  ),

                  if (d.low.isNotEmpty) ...[
                    SectionTitle(tr(ref, 'low_stock')),
                    GroupedList(children: [
                      for (final p in d.low.take(5))
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          child: Row(
                            children: [
                              InitialAvatar(p.name, size: 36, color: AppColors.warning),
                              const SizedBox(width: 12),
                              Expanded(
                                  child: Text(p.name,
                                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
                              Text('${Qty.format(p.stockMilli)} ${p.unit}',
                                  style: AppText.tabular.copyWith(
                                      fontWeight: FontWeight.w700, color: AppColors.warning)),
                            ],
                          ),
                        ),
                    ]),
                  ],

                  SectionTitle(tr(ref, 'recent')),
                  if (d.recent.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                      child: Text('Nothing yet. Bills and changes will appear here.',
                          style: TextStyle(color: AppColors.muted, fontSize: 15)),
                    )
                  else
                    GroupedList(children: [
                      for (final a in d.recent)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                          child: Row(
                            children: [
                              Icon(_icon(a.action), color: AppColors.primary, size: 20),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(_label(a),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                                    Text(shortDate(a.at),
                                        style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                    ]),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _heroStat(String value, String label) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value,
              style: AppText.tabular.copyWith(
                  color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
          Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12)),
        ],
      );

  Widget _action(IconData icon, String label, VoidCallback onTap) => AppCard(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
        onTap: onTap,
        child: Column(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                  color: AppColors.tint, borderRadius: BorderRadius.circular(10)),
              child: Icon(icon, color: AppColors.primary, size: 22),
            ),
            const SizedBox(height: 8),
            Text(label,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          ],
        ),
      );

  static IconData _icon(String a) {
    switch (a) {
      case 'bill_created':
        return Icons.receipt_long_outlined;
      case 'price_changed':
        return Icons.sell_outlined;
      case 'product_created':
        return Icons.add_box_outlined;
      case 'purchase_created':
        return Icons.local_shipping_outlined;
      default:
        return Icons.inventory_2_outlined;
    }
  }

  static String _label(AuditRec a) {
    switch (a.action) {
      case 'bill_created':
        return 'Bill ${a.detail}';
      case 'price_changed':
        // wholesale details are not shown on the home feed
        return a.detail.contains('wholesale') ? 'Price updated' : 'Price: ${a.detail}';
      case 'product_created':
        return 'Product added: ${a.detail}';
      case 'purchase_created':
        return 'Purchase: ${a.detail}';
      case 'stock_in':
        return 'Stock in: ${a.detail}';
      default:
        return 'Stock updated: ${a.detail}';
    }
  }
}
