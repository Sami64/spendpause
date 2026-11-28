import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';

import '../data/spendpause_controller.dart';
import '../domain/models.dart';
import '../domain/money.dart';

class CheckPurchaseScreen extends StatefulWidget {
  const CheckPurchaseScreen({super.key, required this.controller});

  final SpendPauseController controller;

  @override
  State<CheckPurchaseScreen> createState() => _CheckPurchaseScreenState();
}

class _CheckPurchaseScreenState extends State<CheckPurchaseScreen> {
  final _productCtrl = TextEditingController();
  final _merchantCtrl = TextEditingController(text: 'SpendPause Market');
  final _summaryCtrl = TextEditingController();
  final _manualTotalCtrl = TextEditingController();

  PurchaseCheckResult? _result;
  OnlineAlternativesResult? _searchResult;
  String? _imagePath;
  bool _checking = false;
  bool _searching = false;
  String? _pauseBanner;

  @override
  void dispose() {
    _productCtrl.dispose();
    _merchantCtrl.dispose();
    _summaryCtrl.dispose();
    _manualTotalCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final file = await ImagePicker().pickImage(source: source, imageQuality: 85);
      if (file == null) return;
      setState(() => _imagePath = file.path);
      await _runCheck();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Image picker unavailable ($e). Enter the total manually.')),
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
    } catch (e) {
      if (!mounted) return;
      setState(() => _checking = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not analyze purchase ($e). Enter the total manually.')),
      );
    }
  }

  Future<void> _findCheaperOption() async {
    final res = _result;
    final amount = res?.amountMinor ??
        Money.parse(_manualTotalCtrl.text, fallbackCurrency: widget.controller.primaryCurrency)
            ?.amountMinor ??
        0;
    final title = res?.productTitle ?? _productCtrl.text.trim();
    if (title.isEmpty) return;

    setState(() => _searching = true);
    final online = await widget.controller.ai.findCheaperOptions(
      productTitle: title,
      currency: res?.currency ?? widget.controller.primaryCurrency,
      currentAmountMinor: amount,
    );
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
      currency: parsedManual?.currency ??
          res?.currency ??
          widget.controller.primaryCurrency,
      category: res?.suggestedCategory ?? 'Shopping',
      inferenceSource: res?.inferenceSource ?? InferenceSource.manual,
      modelName: res?.modelName,
    );

    setState(() {
      _pauseBanner =
          'Saved to Paused Purchases for 24 hours. Your tracked balance is unchanged.';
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
    final currency = manualParsed?.currency ??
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
            .where((s) =>
                s.limit.category.toLowerCase() ==
                    res.suggestedCategory.toLowerCase() &&
                s.limit.currency.toUpperCase() == currency.toUpperCase())
            .firstOrNull
        : null;

    return Scaffold(
      appBar: AppBar(title: const Text('Check a purchase')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _checking ? null : () => _pickImage(ImageSource.camera),
                icon: const Icon(Icons.photo_camera),
                label: const Text('Shelf photo (local)'),
              ),
              OutlinedButton.icon(
                onPressed: _checking ? null : () => _pickImage(ImageSource.gallery),
                icon: const Icon(Icons.screenshot),
                label: const Text('Checkout screenshot (local)'),
              ),
              OutlinedButton.icon(
                onPressed: _checking
                    ? null
                    : () {
                        _imagePath = null;
                        _merchantCtrl.text = 'SpendPause Market';
                        _productCtrl.text = 'Studio Lite Wireless Earbuds';
                        _summaryCtrl.text =
                            'Order Summary\nStudio Lite Wireless Earbuds x1 - GH₵90.00\nDelivery - GH₵10.00\nOrder Total: GH₵100.00';
                        _manualTotalCtrl.text = '100';
                        _runCheck();
                      },
                icon: const Icon(Icons.bolt),
                label: const Text('GH₵100 fixture'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('check_product_field'),
            controller: _productCtrl,
            decoration: const InputDecoration(
              labelText: 'Product name',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('check_amount_field'),
            controller: _manualTotalCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'Price / Total ($currency)',
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _summaryCtrl,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Pasted checkout description (optional)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Allow cloud fallback for sanitized text'),
            subtitle: const Text('Private photos & account balances never leave your phone.'),
            value: widget.controller.cloudFallbackOptIn,
            onChanged: (v) async {
              await widget.controller.setCloudFallbackOptIn(v);
              setState(() {});
            },
          ),
          FilledButton(
            key: const Key('run_purchase_check_btn'),
            onPressed: _checking ? null : _runCheck,
            child: Text(_checking ? 'Checking…' : 'Preview budget impact'),
          ),
          if (res != null) ...[
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            res.productTitle,
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(fontWeight: FontWeight.bold),
                          ),
                        ),
                        Chip(
                          key: const Key('purchase_check_source_badge'),
                          label: Text(res.inferenceSource.purchaseCheckBadgeLabel),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (res.errorMessage != null) ...[
                      Container(
                        padding: const EdgeInsets.all(10),
                        margin: const EdgeInsets.only(bottom: 8),
                        decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.error_outline, color: Colors.red.shade700, size: 18),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                res.errorMessage!,
                                style: TextStyle(color: Colors.red.shade800, fontWeight: FontWeight.w500),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (projectedAfterPurchase != null)
                      Text(
                        '${Money.format(projectedAfterPurchase, currency: currency)} after purchase',
                        key: const Key('projected_after_purchase_text'),
                        style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: projectedAfterPurchase < 0
                                  ? Colors.red.shade700
                                  : Colors.teal.shade800,
                            ),
                      )
                    else
                      Text(
                        effectiveMinor != null
                            ? '${Money.format(effectiveMinor, currency: currency)} estimated purchase'
                            : 'Enter the exact total above to see budget impact',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    if (trackedMinor != null)
                      Text(
                        'Current tracked balance: ${Money.format(trackedMinor, currency: currency)} (unchanged while pending)',
                      ),
                    if (projectedAfterBills != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        'After upcoming bills (${Money.format(upcomingBillsMinor, currency: currency)}): ${Money.format(projectedAfterBills, currency: currency)}',
                        style: TextStyle(
                          color: projectedAfterBills < 0 ? Colors.red.shade700 : null,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    if (matchedLimit != null && effectiveMinor != null) ...[
                      const SizedBox(height: 8),
                      Builder(builder: (_) {
                        final over = matchedLimit.projectedOverBy(effectiveMinor);
                        final remAfter =
                            matchedLimit.projectedRemainingAfter(effectiveMinor);
                        return Text(
                          over > 0
                              ? '${matchedLimit.limit.category} limit: projects ${Money.format(over, currency: currency)} over your ${Money.format(matchedLimit.limit.limitMinor, currency: currency)} limit.'
                              : '${matchedLimit.limit.category} limit: ${Money.format(remAfter, currency: currency)} remaining after purchase.',
                          style: TextStyle(
                            color: over > 0 ? Colors.red.shade700 : Colors.teal.shade800,
                            fontWeight: FontWeight.w600,
                          ),
                        );
                      }),
                    ],
                    if (_pauseBanner != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        _pauseBanner!,
                        style: TextStyle(
                          color: Colors.teal.shade800,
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
                          child: const Text('Continue'),
                        ),
                        OutlinedButton.icon(
                          key: const Key('find_cheaper_btn'),
                          onPressed: _searching ? null : _findCheaperOption,
                          icon: const Icon(Icons.search),
                          label: Text(_searching ? 'Searching…' : 'Find a cheaper option'),
                        ),
                      ],
                    ),
                  ],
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
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: const [
                        Text(
                          'Cheaper Alternatives',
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
                          'Sources:',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                        ..._searchResult!.sources.map(
                          (s) => Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text('${s.title} — ${s.uri}'),
                          ),
                        ),
                      ],
                      if (_searchResult!.searchSuggestionsHtml != null)
                        const Padding(
                          padding: EdgeInsets.only(top: 8),
                          child: Text(
                            'Google Search Suggestions attached per Gemini API grounding terms.',
                            style: TextStyle(fontSize: 12, color: Colors.black54),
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
