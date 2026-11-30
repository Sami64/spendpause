import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';

import '../data/spendpause_controller.dart';
import '../domain/models.dart';
import '../domain/money.dart';
import 'spend_style.dart';

class CheckPurchaseScreen extends StatefulWidget {
  const CheckPurchaseScreen({super.key, required this.controller});

  final SpendPauseController controller;

  @override
  State<CheckPurchaseScreen> createState() => _CheckPurchaseScreenState();
}

class _CheckPurchaseScreenState extends State<CheckPurchaseScreen> {
  final _productCtrl = TextEditingController();
  final _merchantCtrl = TextEditingController();
  final _summaryCtrl = TextEditingController();
  final _manualTotalCtrl = TextEditingController();

  PurchaseCheckResult? _result;
  OnlineAlternativesResult? _searchResult;
  String? _imagePath;
  bool _checking = false;
  bool _searching = false;
  String? _pauseBanner;

  String get _textAiMode => widget.controller.cloudFallbackOptIn
      ? 'On-device first · Cloud fallback allowed'
      : 'On-device only';

  @override
  void dispose() {
    _productCtrl.dispose();
    _merchantCtrl.dispose();
    _summaryCtrl.dispose();
    _manualTotalCtrl.dispose();
    super.dispose();
  }

  Future<void> _showCheckoutOptions() async {
    final option = await showSpendOptions<_CheckoutOption>(
      context,
      title: 'Import checkout',
      options: const [
        (
          value: _CheckoutOption.camera,
          label: 'Take a photo (on-device only)',
          icon: Icons.camera_alt_outlined,
        ),
        (
          value: _CheckoutOption.gallery,
          label: 'Pick a screenshot (on-device only)',
          icon: Icons.photo_library_outlined,
        ),
        (
          value: _CheckoutOption.text,
          label: 'Paste checkout text',
          icon: Icons.content_paste_outlined,
        ),
      ],
    );
    if (!mounted || option == null) return;

    switch (option) {
      case _CheckoutOption.camera:
        await _pickImage(ImageSource.camera);
      case _CheckoutOption.gallery:
        await _pickImage(ImageSource.gallery);
      case _CheckoutOption.text:
        var text = _summaryCtrl.text;
        final check = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Paste checkout text'),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  initialValue: text,
                  onChanged: (value) => text = value,
                  minLines: 3,
                  maxLines: 5,
                  decoration: const InputDecoration(labelText: 'Checkout text'),
                ),
                const SizedBox(height: 12),
                Text(_textAiMode),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Check text'),
              ),
            ],
          ),
        );
        if (!mounted || check != true || text.trim().isEmpty) return;
        _summaryCtrl.text = text;
        _imagePath = null;
        await _runCheck();
    }
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final file = await ImagePicker().pickImage(
        source: source,
        imageQuality: 85,
      );
      if (file == null) return;
      setState(() => _imagePath = file.path);
      await _runCheck();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Couldn’t open the photo. Enter the total below.'),
          ),
        );
      }
    }
  }

  Future<void> _runCheck() async {
    setState(() {
      _checking = true;
      _pauseBanner = null;
      _searchResult = null;
    });

    FocusManager.instance.primaryFocus?.unfocus();
    final parsedManual = Money.parse(
      _manualTotalCtrl.text,
      fallbackCurrency: widget.controller.primaryCurrency,
    );

    try {
      final res = await widget.controller.runPurchaseCheck(
        merchantName: _merchantCtrl.text.trim().isEmpty
            ? 'Store'
            : _merchantCtrl.text.trim(),
        productTitle: _productCtrl.text.trim().isEmpty
            ? 'Purchase check'
            : _productCtrl.text.trim(),
        visibleSummaryText: _summaryCtrl.text.trim().isEmpty
            ? '${_productCtrl.text} ${_manualTotalCtrl.text}'
            : _summaryCtrl.text.trim(),
        currency: parsedManual?.currency ?? widget.controller.primaryCurrency,
        totalMinor: parsedManual?.amountMinor,
        imagePath: _imagePath,
      );

      if (!mounted) return;
      setState(() {
        _result = res;
        if (res.extractedText != null && res.extractedText!.isNotEmpty) {
          _summaryCtrl.text = res.extractedText!;
        }
        if (_productCtrl.text.trim().isEmpty &&
            res.productTitle.isNotEmpty &&
            res.productTitle != 'Purchase check' &&
            res.productTitle != 'Receipt entry') {
          _productCtrl.text = res.productTitle;
        }
        if (res.amountMinor != null) {
          _manualTotalCtrl.text = (res.amountMinor! / 100).toStringAsFixed(2);
        }
        _checking = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _checking = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Couldn’t check the purchase. Enter the total manually.',
          ),
        ),
      );
    }
  }

  Future<void> _findCheaperOption() async {
    final res = _result;
    final amount =
        res?.amountMinor ??
        Money.parse(
          _manualTotalCtrl.text,
          fallbackCurrency: widget.controller.primaryCurrency,
        )?.amountMinor ??
        0;
    final title = res?.productTitle ?? _productCtrl.text.trim();
    if (title.isEmpty) return;

    setState(() => _searching = true);
    final online = await widget.controller.ai.findCheaperOptions(
      productTitle: title,
      currency: res?.currency ?? widget.controller.primaryCurrency,
      currentAmountMinor: amount,
    );
    if (!mounted) return;
    setState(() {
      _searchResult = online;
      _searching = false;
    });
  }

  Future<void> _pauseFor24Hours() async {
    final res = _result;
    final parsedManual = Money.parse(
      _manualTotalCtrl.text,
      fallbackCurrency: res?.currency ?? widget.controller.primaryCurrency,
    );
    final amountMinor = parsedManual?.amountMinor ?? res?.amountMinor ?? 0;

    await widget.controller.pausePurchase24h(
      title: res?.productTitle ?? _productCtrl.text.trim(),
      merchant: res?.merchantName ?? _merchantCtrl.text.trim(),
      amountMinor: amountMinor,
      currency:
          parsedManual?.currency ??
          res?.currency ??
          widget.controller.primaryCurrency,
      category: res?.suggestedCategory ?? 'Shopping',
      inferenceSource: res?.inferenceSource ?? InferenceSource.manual,
      modelName: res?.modelName,
    );

    if (!mounted) return;
    setState(() {
      _pauseBanner = 'Saved for 24 hours.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final res = _result;
    final manualParsed = Money.parse(
      _manualTotalCtrl.text,
      fallbackCurrency: res?.currency ?? widget.controller.primaryCurrency,
    );
    final effectiveMinor = manualParsed?.amountMinor ?? res?.amountMinor;
    final currency =
        manualParsed?.currency ??
        res?.currency ??
        widget.controller.primaryCurrency;

    final trackedMinor = widget.controller.trackedTotalsByCurrency[currency];
    final projectedAfterPurchase =
        (trackedMinor != null && effectiveMinor != null)
        ? trackedMinor - effectiveMinor
        : null;
    final upcomingBillsMinor = widget.controller.primaryCurrency == currency
        ? widget.controller.primaryUpcomingBillsMinor
        : 0;
    final projectedAfterBills =
        (projectedAfterPurchase != null && upcomingBillsMinor > 0)
        ? projectedAfterPurchase - upcomingBillsMinor
        : null;

    final matchedLimit = res != null
        ? widget.controller
              .currentCategoryLimitStatuses()
              .where(
                (s) =>
                    s.limit.category.toLowerCase() ==
                        res.suggestedCategory.toLowerCase() &&
                    s.limit.currency.toUpperCase() == currency.toUpperCase(),
              )
              .firstOrNull
        : null;

    return Scaffold(
      appBar: AppBar(),
      body: SpendForm(
        title: 'Check a purchase',
        children: [
          SpendGroup(
            fields: true,
            children: [
              TextField(
                key: const Key('check_product_field'),
                controller: _productCtrl,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(labelText: 'Item'),
              ),
              TextField(
                key: const Key('check_amount_field'),
                controller: _manualTotalCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: 'Total',
                  suffixText: currency,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SpendNote(
            _imagePath == null
                ? _textAiMode
                : 'On-device only · Checkout photo stays on this device',
          ),
          const SizedBox(height: 12),
          FilledButton(
            key: const Key('run_purchase_check_btn'),
            onPressed: _checking ? null : _runCheck,
            child: Text(_checking ? 'Checking…' : 'Check price'),
          ),
          TextButton.icon(
            onPressed: _checking ? null : _showCheckoutOptions,
            icon: const Icon(Icons.document_scanner_outlined, size: 19),
            label: const Text('Import checkout'),
          ),
          if (spendShowFixtures)
            TextButton(
              onPressed: _checking
                  ? null
                  : () {
                      _imagePath = null;
                      _merchantCtrl.text = 'SpendPause Market';
                      _productCtrl.text = 'Studio Lite Wireless Earbuds';
                      _summaryCtrl.text = 'Order Summary\nStudio Lite Wireless Earbuds x1 - GH₵90.00\nDelivery - GH₵10.00\nOrder Total: GH₵100.00';
                      _manualTotalCtrl.text = '100';
                      _runCheck();
                    },
              child: const Text('GH₵100 fixture'),
            ),
          if (res != null) ...[
            const SizedBox(height: 16),
            SpendReveal(
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        res.productTitle,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      Chip(
                        key: const Key('purchase_check_source_badge'),
                        label: Text(
                          res.inferenceSource == InferenceSource.manual
                              ? (res.amountMinor == null
                                    ? 'Manual total needed'
                                    : 'Total checked without AI')
                              : res.inferenceSource.purchaseCheckBadgeLabel,
                        ),
                      ),
                      if (res.modelName case final model?)
                        SpendNote(switch (model) {
                          'apple-foundation-models-system-language-model' =>
                            'Apple Foundation Models · Firebase AI Logic',
                          'gemini-nano-4-preview' =>
                            'Gemini Nano 4 Preview · Firebase AI Logic',
                          'gemini-nano-4-fast-preview' =>
                            'Gemini Nano 4 Fast Preview · Firebase AI Logic',
                          'gemini-nano-stable' =>
                            'Gemini Nano · Firebase AI Logic',
                          _ => '$model · Firebase AI Logic',
                        }),
                      if (res.fallbackReason case final reason?)
                        SpendNote(reason),
                      const SizedBox(height: 8),
                      if (res.errorMessage case final message?)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            message,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                      if (projectedAfterPurchase != null)
                        Text(
                          '${Money.format(projectedAfterPurchase, currency: currency)} after purchase',
                          key: const Key('projected_after_purchase_text'),
                          style: Theme.of(context).textTheme.headlineSmall
                              ?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: projectedAfterPurchase < 0
                                    ? Theme.of(context).colorScheme.error
                                    : Theme.of(context).colorScheme.primary,
                              ),
                        )
                      else
                        Text(
                          effectiveMinor != null
                              ? '${Money.format(effectiveMinor, currency: currency)} estimated total'
                              : 'Enter the total to check your balance.',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      if (trackedMinor != null)
                        Text(
                          '${Money.format(trackedMinor, currency: currency)} tracked now',
                        ),
                      if (projectedAfterBills != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          '${Money.format(projectedAfterBills, currency: currency)} after bills',
                          style: TextStyle(
                            color: projectedAfterBills < 0
                                ? Theme.of(context).colorScheme.error
                                : null,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      if (matchedLimit != null && effectiveMinor != null) ...[
                        const SizedBox(height: 8),
                        Builder(
                          builder: (_) {
                            final over = matchedLimit.projectedOverBy(
                              effectiveMinor,
                            );
                            final remAfter = matchedLimit
                                .projectedRemainingAfter(effectiveMinor);
                            return Text(
                              over > 0
                                  ? '${Money.format(over, currency: currency)} over your ${matchedLimit.limit.category} limit.'
                                  : '${Money.format(remAfter, currency: currency)} left for ${matchedLimit.limit.category}.',
                              style: TextStyle(
                                color: over > 0
                                    ? Theme.of(context).colorScheme.error
                                    : Theme.of(context).colorScheme.primary,
                                fontWeight: FontWeight.w600,
                              ),
                            );
                          },
                        ),
                      ],
                      if (_pauseBanner != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          _pauseBanner!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton(
                            key: const Key('wait_24h_btn'),
                            onPressed: _pauseFor24Hours,
                            child: const Text('Wait 24 hours'),
                          ),
                          OutlinedButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('Done'),
                          ),
                          OutlinedButton.icon(
                            key: const Key('find_cheaper_btn'),
                            onPressed: _searching ? null : _findCheaperOption,
                            icon: const Icon(Icons.search),
                            label: Text(
                              _searching
                                  ? 'Searching…'
                                  : 'Look for a lower price',
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
          if (_searchResult != null) ...[
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: const [
                        Text(
                          'Lower prices',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        Chip(label: Text('Online search')),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (_searchResult!.errorMessage != null) ...[
                      Text(_searchResult!.errorMessage!),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: _findCheaperOption,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Retry search'),
                      ),
                    ] else ...[
                      Text(_searchResult!.summaryText),
                      if (_searchResult!.sources.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        const Text(
                          'Sources',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                        ..._searchResult!.sources.map(
                          (s) => Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: SelectableText('${s.title}\n${s.uri}'),
                          ),
                        ),
                      ],
                      if (_searchResult!.searchSuggestionsHtml != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            'Google Search suggestions',
                            style: TextStyle(
                              fontSize: 12,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

enum _CheckoutOption { camera, gallery, text }
