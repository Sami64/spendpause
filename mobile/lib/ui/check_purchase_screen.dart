import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';

import '../data/purchase_coach.dart';
import '../data/spendpause_controller.dart';
import '../domain/models.dart';
import '../domain/money.dart';
import '../domain/receipt_text_validation.dart';
import 'purchase_coach_screen.dart';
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
  ({String from, String to, double rate})? _projectionRate;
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
      if (!mounted) return;
      _productCtrl.clear();
      _manualTotalCtrl.clear();
      _summaryCtrl.clear();
      setState(() {
        _imagePath = file.path;
        _result = null;
      });
      await _runCheck(photoPath: file.path);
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

  Future<void> _retryCheckoutPhotoInCloud() async {
    final photoPath = _imagePath;
    if (photoPath == null || _checking) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Send this checkout photo to cloud AI?'),
        content: const Text(
          'Gemini will process the same photo online. It may include billing '
          'details. This permission applies only to this photo.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Retry with cloud AI'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || _imagePath != photoPath) return;
    await _runCheck(photoPath: photoPath, retryPhotoInCloud: true);
  }

  Future<void> _runCheck({
    String? photoPath,
    bool retryPhotoInCloud = false,
  }) async {
    final previousTitle = _result?.productTitle;
    setState(() {
      _checking = true;
      _pauseBanner = null;
      _searchResult = null;
    });

    FocusManager.instance.primaryFocus?.unfocus();
    final parsedManual = Money.parse(
      _manualTotalCtrl.text,
      fallbackCurrency: _result?.currency ?? widget.controller.primaryCurrency,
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
        imagePath: photoPath,
        retryPhotoInCloud: retryPhotoInCloud,
      );

      final base = widget.controller.primaryCurrency;
      final rate = res.currency == base || res.amountMinor == null
          ? null
          : await widget.controller.exchangeRates.rate(res.currency, base);
      if (!mounted) return;
      setState(() {
        _result = res;
        _projectionRate = rate == null
            ? null
            : (from: res.currency, to: base, rate: rate);
        if (res.extractedText != null && res.extractedText!.isNotEmpty) {
          _summaryCtrl.text = res.extractedText!;
        }
        final currentTitle = _productCtrl.text.trim();
        if ((currentTitle.isEmpty ||
                (retryPhotoInCloud && currentTitle == previousTitle)) &&
            res.productTitle.isNotEmpty &&
            res.productTitle != 'Purchase check' &&
            res.productTitle != 'Receipt entry') {
          _productCtrl.text = res.productTitle;
        }
        if (res.amountMinor != null) {
          _manualTotalCtrl.text = (res.amountMinor! / 100).toStringAsFixed(2);
        }
        if (photoPath == null ||
            (res.amountMinor != null &&
                res.productTitle.isNotEmpty &&
                res.errorMessage == null)) {
          _imagePath = null;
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
    final manual = Money.parse(
      _manualTotalCtrl.text,
      fallbackCurrency: res?.currency ?? widget.controller.primaryCurrency,
    );
    final amount = manual?.amountMinor ?? res?.amountMinor;
    final title = _productCtrl.text.trim();
    if (amount == null || !canSearchLowerPrice(title, amount)) return;

    setState(() => _searching = true);
    final online = await widget.controller.ai.findCheaperOptions(
      productTitle: title,
      currency:
          manual?.currency ??
          res?.currency ??
          widget.controller.primaryCurrency,
      currentAmountMinor: amount,
    );
    if (!mounted) return;
    setState(() {
      if (identical(res, _result) &&
          !_checking &&
          title == _productCtrl.text.trim() &&
          manual ==
              Money.parse(
                _manualTotalCtrl.text,
                fallbackCurrency:
                    res?.currency ?? widget.controller.primaryCurrency,
              )) {
        _searchResult = online;
      }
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

    final projectionRate = _projectionRate;
    final baseCurrency = widget.controller.primaryCurrency;
    final totals = widget.controller.trackedTotalsByCurrency;
    final hasEstimate =
        projectionRate != null &&
        projectionRate.from == currency &&
        projectionRate.to == baseCurrency &&
        effectiveMinor != null;
    final budgetCurrency = hasEstimate ? baseCurrency : currency;
    final budgetAmount = hasEstimate
        ? (effectiveMinor * projectionRate.rate).round()
        : effectiveMinor;
    final trackedMinor = totals[budgetCurrency];
    final projectedAfterPurchase =
        (trackedMinor != null && budgetAmount != null)
        ? trackedMinor - budgetAmount
        : null;
    final upcomingBillsMinor =
        widget.controller.primaryCurrency == budgetCurrency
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
                    s.limit.currency.toUpperCase() ==
                        budgetCurrency.toUpperCase(),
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
                onChanged: (_) => setState(() => _searchResult = null),
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(labelText: 'Item'),
              ),
              TextField(
                key: const Key('check_amount_field'),
                controller: _manualTotalCtrl,
                onChanged: (_) => setState(() => _searchResult = null),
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
                : 'Checkout photo · Cloud AI requires your approval',
          ),
          const SizedBox(height: 12),
          FilledButton(
            key: const Key('run_purchase_check_btn'),
            onPressed: _checking ? null : () => _runCheck(),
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
                        res.productTitle.isEmpty
                            ? 'Purchase check'
                            : res.productTitle,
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
                      if (_imagePath != null)
                        OutlinedButton.icon(
                          onPressed: _checking
                              ? null
                              : _retryCheckoutPhotoInCloud,
                          icon: const Icon(Icons.cloud_outlined),
                          label: const Text('Retry with cloud AI'),
                        ),
                      if (hasEstimate && budgetAmount != null)
                        SpendNote(
                          '${Money.format(effectiveMinor, currency: currency)}'
                          ' · Estimated ${Money.format(budgetAmount, currency: budgetCurrency)}',
                        ),
                      if (projectedAfterPurchase != null)
                        Text(
                          '${Money.format(projectedAfterPurchase, currency: budgetCurrency)} after purchase',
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
                          '${Money.format(trackedMinor, currency: budgetCurrency)} tracked now',
                        ),
                      if (projectedAfterBills != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          '${Money.format(projectedAfterBills, currency: budgetCurrency)} after bills',
                          style: TextStyle(
                            color: projectedAfterBills < 0
                                ? Theme.of(context).colorScheme.error
                                : null,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      if (matchedLimit != null && budgetAmount != null) ...[
                        const SizedBox(height: 8),
                        Builder(
                          builder: (_) {
                            final over = matchedLimit.projectedOverBy(
                              budgetAmount,
                            );
                            final remAfter = matchedLimit
                                .projectedRemainingAfter(budgetAmount);
                            return Text(
                              over > 0
                                  ? '${Money.format(over, currency: budgetCurrency)} over your ${matchedLimit.limit.category} limit.'
                                  : '${Money.format(remAfter, currency: budgetCurrency)} left for ${matchedLimit.limit.category}.',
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
                      if (!canSearchLowerPrice(
                        _productCtrl.text,
                        effectiveMinor,
                      ))
                        const SpendNote(
                          'Enter the item name and total to search online.',
                        ),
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
                          if (budgetAmount != null && budgetAmount > 0)
                            OutlinedButton.icon(
                              onPressed: _checking
                                  ? null
                                  : () {
                                      Navigator.of(context).push(
                                        MaterialPageRoute<void>(
                                          builder: (_) => PurchaseCoachScreen(
                                            facts: PurchaseCoachFacts(
                                              controller: widget.controller,
                                              amountMinor: budgetAmount,
                                              currency: budgetCurrency,
                                              category: res.suggestedCategory,
                                              isEstimate: hasEstimate,
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                              icon: const Icon(Icons.chat_bubble_outline),
                              label: const Text('Ask before you buy'),
                            ),
                          OutlinedButton.icon(
                            key: const Key('find_cheaper_btn'),
                            onPressed:
                                _searching ||
                                    _checking ||
                                    !canSearchLowerPrice(
                                      _productCtrl.text,
                                      effectiveMinor,
                                    )
                                ? null
                                : _findCheaperOption,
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
