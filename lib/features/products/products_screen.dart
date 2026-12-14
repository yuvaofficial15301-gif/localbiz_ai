import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/database/app_database.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/money.dart';
import '../../shared/models/models.dart';
import '../../shared/widgets/widgets.dart';
import 'product_detail_screen.dart';
import 'product_form_screen.dart';

class ProductQuery {
  final String text;
  final String filter;
  final String sort;
  final String category;
  const ProductQuery({this.text = '', this.filter = 'all', this.sort = 'name', this.category = ''});
  ProductQuery copy({String? text, String? filter, String? sort, String? category}) =>
      ProductQuery(
          text: text ?? this.text,
          filter: filter ?? this.filter,
          sort: sort ?? this.sort,
          category: category ?? this.category);
}

final productQueryProvider = StateProvider<ProductQuery>((ref) => const ProductQuery());

final productsProvider = FutureProvider.autoDispose<List<Product>>((ref) async {
  ref.watch(refreshProvider);
  final q = ref.watch(productQueryProvider);
  final s = ref.read(authProvider).session!;
  return ref.read(svcProvider).products.list(s,
      query: q.text, filter: q.filter, sort: q.sort, category: q.category);
});

final categoriesProvider = FutureProvider.autoDispose<List<String>>((ref) async {
  ref.watch(refreshProvider);
  return ref.read(svcProvider).products.categories();
});

class ProductsScreen extends ConsumerWidget {
  const ProductsScreen({super.key});

  Future<void> _export(BuildContext context, WidgetRef ref) async {
    try {
      final s = sess(ref);
      final csv = await ref.read(svcProvider).products.exportCsv(s);
      final dir = await getTemporaryDirectory();
      final f = File(p.join(dir.path, 'localbiz_products.csv'));
      await f.writeAsString(csv);
      await Share.shareXFiles([XFile(f.path)], text: 'LocalBiz AI products');
    } catch (e) {
      toast(context, '$e', error: true);
    }
  }

  Future<void> _import(BuildContext context, WidgetRef ref) async {
    try {
      final r = await FilePicker.platform.pickFiles(type: FileType.any);
      if (r == null || r.files.single.path == null) return;
      final text = await File(r.files.single.path!).readAsString();
      final res = await ref.read(svcProvider).products.importCsv(sess(ref), text);
      ref.read(refreshProvider.notifier).state++;
      if (!context.mounted) return;
      await showDialog(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Import finished'),
          content: Text(
              'Added: ${res.added}\nSkipped (already exist): ${res.skipped}'
              '${res.errors.isEmpty ? '' : '\n\nProblems:\n${res.errors.take(8).join('\n')}'}'),
          actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
        ),
      );
    } catch (e) {
      if (context.mounted) toast(context, '$e', error: true);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(authProvider).session!;
    final q = ref.watch(productQueryProvider);
    final list = ref.watch(productsProvider);
    final cats = ref.watch(categoriesProvider).valueOrNull ?? const <String>[];
    final canEdit = s.can(Perm.editProducts);
    return Scaffold(
      appBar: AppBar(
        title: Text(tr(ref, 'nav_products')),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Sort',
            icon: const Icon(Icons.swap_vert),
            onSelected: (v) => ref.read(productQueryProvider.notifier).state = q.copy(sort: v),
            itemBuilder: (c) => const [
              PopupMenuItem(value: 'name', child: Text('Name (A to Z)')),
              PopupMenuItem(value: 'stock', child: Text('Lowest stock first')),
              PopupMenuItem(value: 'price', child: Text('Highest price first')),
              PopupMenuItem(value: 'updated', child: Text('Recently updated')),
            ],
          ),
          if (canEdit)
            PopupMenuButton<String>(
              onSelected: (v) => v == 'import' ? _import(context, ref) : _export(context, ref),
              itemBuilder: (c) => const [
                PopupMenuItem(value: 'import', child: Text('Import from CSV')),
                PopupMenuItem(value: 'export', child: Text('Export to CSV')),
              ],
            ),
        ],
      ),
      floatingActionButton: canEdit
          ? FloatingActionButton.extended(
              heroTag: 'add_product',
              onPressed: () => Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => const ProductFormScreen())),
              icon: const Icon(Icons.add),
              label: const Text('Add product'),
            )
          : null,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search, color: AppColors.muted),
                hintText: '${tr(ref, 'search')} ${tr(ref, 'nav_products').toLowerCase()}',
              ),
              onChanged: (v) => ref.read(productQueryProvider.notifier).state = q.copy(text: v),
            ),
          ),
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                for (final f in const [
                  ['all', 'All'], ['active', 'Active'], ['low', 'Low stock'], ['inactive', 'Inactive']
                ])
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: ChoiceChip(
                      label: Text(f[1]),
                      selected: q.filter == f[0],
                      onSelected: (_) =>
                          ref.read(productQueryProvider.notifier).state = q.copy(filter: f[0]),
                    ),
                  ),
                for (final c in cats)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: FilterChip(
                      label: Text(c),
                      selected: q.category == c,
                      onSelected: (v) => ref.read(productQueryProvider.notifier).state =
                          q.copy(category: v ? c : ''),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          const Divider(height: 1),
          Expanded(
            child: list.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, st) => ErrorState(e),
              data: (items) {
                if (items.isEmpty) {
                  final searching = q.text.isNotEmpty || q.filter != 'all' || q.category.isNotEmpty;
                  return Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      EmptyState(
                          searching
                              ? 'No products match your search.'
                              : (canEdit
                                  ? 'No products yet.\nAdd your first product, or tell the assistant:\n"Add rice, retail price 60 rupees, unit kilogram"'
                                  : 'No products found.'),
                          icon: Icons.inventory_2_outlined),
                    ],
                  );
                }
                return Container(
                  color: Colors.white,
                  child: ListView.separated(
                    padding: const EdgeInsets.only(bottom: 90),
                    itemCount: items.length,
                    separatorBuilder: (c, i) => const Divider(height: 1, indent: 72),
                    itemBuilder: (c, i) => _row(context, items[i]),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, Product p) {
    final subtitle = StringBuffer();
    subtitle.write(p.retail == null
        ? 'No retail price'
        : '${Money.format(p.retail!)} / ${p.unit}');
    if (p.category.isNotEmpty) subtitle.write('  •  ${p.category}');
    return InkWell(
      onTap: () => Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => ProductDetailScreen(productId: p.id))),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            InitialAvatar(p.name, color: p.active ? AppColors.primary : AppColors.muted),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(p.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: p.active ? AppColors.text : AppColors.muted)),
                  const SizedBox(height: 2),
                  Text(subtitle.toString(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.tabular.copyWith(fontSize: 13, color: AppColors.muted)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text('${Qty.format(p.stockMilli)} ${p.unit}',
                    style: AppText.tabular.copyWith(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: p.isLow ? AppColors.warning : AppColors.text)),
                if (p.isLow) const Pill('Low', color: AppColors.warning),
                if (!p.active) const Pill('Inactive', color: AppColors.muted),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
