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
import '../products/products_screen.dart';

class DashData {
  final SalesSummary today;
  final int yesterdayTotal;
  final List<DailySales> week;
  final bool showSales;
  final int productCount;
  final List<Product> low;
  final List<AuditRec> recent;
  const DashData(this.today, this.yesterdayTotal, this.week, this.showSales,
      this.productCount, this.low, this.recent);
}

final dashProvider = FutureProvider.autoDispose<DashData>((ref) async {
  ref.watch(refreshProvider);
  final svc = ref.watch(svcProvider);
  final s = ref.read(authProvider).session!;
  final showSales = s.can(Perm.viewReports);
  final now = DateTime.now();
  final todayStart = DateTime(now.year, now.month, now.day);
  final today = showSales ? await svc.reports.today(s) : const SalesSummary(0, 0);
  final yesterday = showSales
      ? (await svc.reports
              .summary(s, todayStart.subtract(const Duration(days: 1)), todayStart))
          .total
      : 0;
  final week = showSales ? await svc.reports.lastDays(s, 7) : <DailySales>[];
  final count = await svc.products.count();
  final low = await svc.inventory.lowStock(s);
  final recent = await svc.audit.activityFeed();
  return DashData(today, yesterday, week, showSales, count, low, recent);
});

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(profileProvider).valueOrNull;
    final session = ref.watch(authProvider).session;
    final dash = ref.watch(dashProvider);
    final online = ref.watch(onlineProvider).valueOrNull ?? false;
    final hour = DateTime.now().hour;
    final greet = hour < 12 ? 'Good morning' : (hour < 17 ? 'Good afternoon' : 'Good evening');
    final labels = _Labels(
      todaySales: tr(ref, 'today_sales'),
      bills: tr(ref, 'bills'),
      products: tr(ref, 'nav_products'),
      low: tr(ref, 'low_stock'),
    );

    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        color: AppColors.primary,
        onRefresh: () async => ref.read(refreshProvider.notifier).state++,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
          children: [
            // ------------------------------------------------ header
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                const AppLogo(size: 40),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(profile?.shopName ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 19, fontWeight: FontWeight.w700, letterSpacing: -0.2)),
                      Text('$greet, ${session?.name ?? ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13, color: AppColors.muted)),
                    ],
                  ),
                ),
                _StatusDot(online: online, label: tr(ref, online ? 'online' : 'offline')),
              ],
            ),
            const SizedBox(height: 16),

            dash.when(
              loading: () => const SizedBox(
                  height: 200, child: Center(child: CircularProgressIndicator())),
              error: (e, st) => ErrorState(e),
              data: (d) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (d.showSales) ...[
                    _SalesCard(d: d, l: labels),
                    const SizedBox(height: 12),
                    _WeekCard(days: d.week),
                    const SizedBox(height: 12),
                  ] else
                    _StatsCard(d: d, l: labels),
                  if (d.productCount == 0) ...[
                    _GetStarted(onAdd: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const ProductFormScreen()))),
                    const SizedBox(height: 12),
                  ],

                  // ------------------------------------------------ assistant
                  _AssistantBar(
                    title: tr(ref, 'talk_title'),
                    onOpen: () => openAssistant(context),
                    onMic: () => openAssistant(context, autoListen: true),
                  ),
                  const SizedBox(height: 12),

                  // ------------------------------------------------ quick actions
                  Row(
                    children: [
                      Expanded(
                          child: _QuickAction(Icons.receipt_long_outlined, 'New bill',
                              () => ref.read(tabProvider.notifier).state = 2)),
                      const SizedBox(width: 10),
                      Expanded(
                          child: _QuickAction(Icons.add_box_outlined, 'Add product', () {
                        Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) => const ProductFormScreen()));
                      })),
                      const SizedBox(width: 10),
                      Expanded(
                          child: _QuickAction(Icons.inventory_2_outlined, 'Stock', () {
                        ref.read(productQueryProvider.notifier).state =
                            const ProductQuery(sort: 'stock');
                        ref.read(tabProvider.notifier).state = 1;
                      })),
                      const SizedBox(width: 10),
                      Expanded(
                          child: _QuickAction(Icons.insights_outlined, 'Reports', () {
                        ref.read(historyTabProvider.notifier).state = 1;
                        ref.read(tabProvider.notifier).state = 3;
                      })),
                    ],
                  ),

                  // ------------------------------------------------ low stock
                  if (d.low.isNotEmpty) ...[
                    _SectionHeader(
                      tr(ref, 'low_stock'),
                      action: 'View all',
                      onAction: () {
                        ref.read(productQueryProvider.notifier).state =
                            const ProductQuery(filter: 'low');
                        ref.read(tabProvider.notifier).state = 1;
                      },
                    ),
                    GroupedList(children: [
                      for (final p in d.low.take(4))
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                          child: Row(
                            children: [
                              InitialAvatar(p.name, size: 36, color: AppColors.warning),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(p.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontSize: 15, fontWeight: FontWeight.w600)),
                              ),
                              Text('${Qty.format(p.stockMilli)} ${p.unit}',
                                  style: AppText.tabular.copyWith(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.warning)),
                            ],
                          ),
                        ),
                    ]),
                  ],

                  // ------------------------------------------------ recent activity
                  _SectionHeader(tr(ref, 'recent')),
                  if (d.recent.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                      child: Text('Bills and changes will appear here.',
                          style: TextStyle(color: AppColors.muted, fontSize: 14)),
                    )
                  else
                    GroupedList(children: [
                      for (final a in d.recent.take(6))
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                          child: Row(
                            children: [
                              Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  color: AppColors.tint,
                                  borderRadius: BorderRadius.circular(9),
                                ),
                                child: Icon(_icon(a.action), color: AppColors.primary, size: 18),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(_label(a),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            fontSize: 14, fontWeight: FontWeight.w600)),
                                    Text(shortDate(a.at),
                                        style: const TextStyle(
                                            fontSize: 12, color: AppColors.muted)),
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

// ---------------------------------------------------------------- pieces

class _StatusDot extends StatelessWidget {
  final bool online;
  final String label;
  const _StatusDot({required this.online, required this.label});
  @override
  Widget build(BuildContext context) {
    final c = online ? AppColors.warning : AppColors.success;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Text(label,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.text)),
        ],
      ),
    );
  }
}

class _Labels {
  final String todaySales;
  final String bills;
  final String products;
  final String low;
  const _Labels(
      {required this.todaySales, required this.bills, required this.products, required this.low});
}

class _SalesCard extends StatelessWidget {
  final DashData d;
  final _Labels l;
  const _SalesCard({required this.d, required this.l});

  @override
  Widget build(BuildContext context) {
    final date = DateFormat('EEE, d MMM').format(DateTime.now());
    String? delta;
    var up = true;
    if (d.yesterdayTotal > 0) {
      final pct = ((d.today.total - d.yesterdayTotal) * 100 / d.yesterdayTotal).round();
      up = pct >= 0;
      delta = '${up ? '+' : ''}$pct% vs yesterday';
    } else if (d.today.total > 0) {
      delta = 'First sales';
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
      decoration: BoxDecoration(
        color: AppColors.primary,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(l.todaySales,
                  style: const TextStyle(color: Colors.white70, fontSize: 14, fontWeight: FontWeight.w500)),
              const Spacer(),
              Text(date, style: const TextStyle(color: Colors.white60, fontSize: 12)),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(Money.format(d.today.total),
                      style: AppText.tabular.copyWith(
                          color: Colors.white, fontSize: 36, fontWeight: FontWeight.w700, height: 1.1)),
                ),
              ),
              if (delta != null) ...[
                const SizedBox(width: 10),
                Container(
                  margin: const EdgeInsets.only(bottom: 5),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.14),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(up ? Icons.arrow_upward : Icons.arrow_downward,
                          size: 12, color: up ? AppColors.secondary : const Color(0xFFFFCC80)),
                      const SizedBox(width: 3),
                      Text(delta,
                          style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),
          Container(height: 1, color: Colors.white.withOpacity(0.16)),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(child: _metric('${d.today.count}', l.bills)),
              _vline(),
              Expanded(child: _metric('${d.productCount}', l.products)),
              _vline(),
              Expanded(child: _metric('${d.low.length}', l.low)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _vline() => Container(width: 1, height: 30, color: Colors.white.withOpacity(0.16));

  Widget _metric(String v, String l) => Column(
        children: [
          Text(v,
              style: AppText.tabular.copyWith(
                  color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Text(l,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white70, fontSize: 12)),
        ],
      );
}

/// For staff who cannot see sales: simple counts instead.
class _StatsCard extends StatelessWidget {
  final DashData d;
  final _Labels l;
  const _StatsCard({required this.d, required this.l});
  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(child: StatCard(l.products, '${d.productCount}', Icons.inventory_2_outlined)),
        const SizedBox(width: 10),
        Expanded(
            child: StatCard(l.low, '${d.low.length}', Icons.warning_amber_rounded,
                color: d.low.isEmpty ? AppColors.success : AppColors.warning)),
      ],
    );
  }
}

class _WeekCard extends StatelessWidget {
  final List<DailySales> days;
  const _WeekCard({required this.days});
  @override
  Widget build(BuildContext context) {
    if (days.isEmpty) return const SizedBox.shrink();
    final total = days.fold<int>(0, (a, b) => a + b.total);
    final maxV = days.fold<int>(0, (a, b) => b.total > a ? b.total : a);
    return AppCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('Last 7 days',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
              const Spacer(),
              Text(Money.format(total),
                  style: AppText.tabular.copyWith(fontSize: 14, color: AppColors.muted)),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 72,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < days.length; i++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Container(
                            height: maxV == 0 ? 4 : (52.0 * days[i].total / maxV) + 4,
                            decoration: BoxDecoration(
                              color: i == days.length - 1 ? AppColors.primary : AppColors.secondary,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(DateFormat('E').format(days[i].day).substring(0, 1),
                              style: const TextStyle(fontSize: 11, color: AppColors.muted)),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GetStarted extends StatelessWidget {
  final VoidCallback onAdd;
  const _GetStarted({required this.onAdd});
  @override
  Widget build(BuildContext context) {
    return AppCard(
      color: AppColors.tint,
      child: Row(
        children: [
          const Icon(Icons.rocket_launch_outlined, color: AppColors.primary, size: 28),
          const SizedBox(width: 14),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Add your first product',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                SizedBox(height: 2),
                Text('Then ask prices and make bills by voice.',
                    style: TextStyle(fontSize: 13, color: AppColors.muted)),
              ],
            ),
          ),
          TextButton(onPressed: onAdd, child: const Text('Add')),
        ],
      ),
    );
  }
}

/// Compact full-width assistant entry: tap to type, or tap the mic to speak.
class _AssistantBar extends StatelessWidget {
  final String title;
  final VoidCallback onOpen;
  final VoidCallback onMic;
  const _AssistantBar({required this.title, required this.onOpen, required this.onMic});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        maxLines: 2,
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 3),
                    const Text('Try: "Rice price enna?"',
                        style: TextStyle(fontSize: 13, color: AppColors.muted)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Material(
                color: AppColors.primary,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: onMic,
                  child: const SizedBox(
                    width: 58,
                    height: 58,
                    child: Icon(Icons.mic, color: Colors.white, size: 30),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _QuickAction(this.icon, this.label, this.onTap);
  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
      onTap: onTap,
      child: Column(
        children: [
          Icon(icon, color: AppColors.primary, size: 24),
          const SizedBox(height: 7),
          Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final String? action;
  final VoidCallback? onAction;
  const _SectionHeader(this.title, {this.action, this.onAction});
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 20, 2, 8),
      child: Row(
        children: [
          Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          const Spacer(),
          if (action != null)
            InkWell(
              onTap: onAction,
              child: Text(action!,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.primary)),
            ),
        ],
      ),
    );
  }
}
