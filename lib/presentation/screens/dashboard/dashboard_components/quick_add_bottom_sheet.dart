import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:trueledger/core/theme/theme.dart';
import 'package:trueledger/presentation/providers/usecase_providers.dart';
import 'package:trueledger/domain/usecases/add_transaction_usecase.dart';
import 'package:trueledger/presentation/providers/notification_provider.dart';
import 'package:trueledger/core/utils/result.dart';
import 'package:trueledger/core/services/notification_service.dart';
import 'package:trueledger/core/utils/hash_utils.dart';
import 'package:trueledger/presentation/providers/category_provider.dart';
import 'package:trueledger/presentation/providers/repository_providers.dart';
import 'package:trueledger/presentation/screens/settings/manage_categories.dart';
import 'package:trueledger/domain/models/models.dart';
import 'package:trueledger/domain/services/personalization_service.dart';
import 'package:trueledger/presentation/providers/dashboard_provider.dart';
import 'package:trueledger/core/utils/currency_formatter.dart';
import 'package:trueledger/l10n/app_localizations.dart';
import 'package:trueledger/presentation/components/apple_style.dart';
import 'package:trueledger/domain/logic/quick_entry_parser.dart';

class QuickAddBottomSheet extends ConsumerStatefulWidget {
  const QuickAddBottomSheet({super.key});

  @override
  ConsumerState<QuickAddBottomSheet> createState() =>
      _QuickAddBottomSheetState();
}

class _QuickAddBottomSheetState extends ConsumerState<QuickAddBottomSheet> {
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _noteController = TextEditingController();
  DateTime _selectedDate = DateTime.now();
  String _selectedCategory = ''; // Will be set when categories load
  String? _suggestedCategory;
  String? _suggestedPaymentMethod;
  String? _suggestedReason;
  QuickAddPreset? _shortcutSuggestion;
  String? _paymentMethod;
  final List<String> _paymentMethods = [
    'Cash',
    'UPI',
    'Net Banking',
    'Generic Card'
  ];
  Set<String> _creditCardNames = {};
  final FocusNode _focusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _categoryKey = GlobalKey();
  final GlobalKey _paymentKey = GlobalKey();
  bool _isInitialized = false;

  /// What the free-text note was understood as (null if nothing structured).
  ParsedQuickEntry? _parsed;

  /// Whether the amount/date currently shown came from the note text, so they
  /// can be updated or cleared as the user keeps typing without ever
  /// overwriting a value the user entered by hand.
  bool _amountFromText = false;
  bool _dateFromText = false;

  @override
  void initState() {
    super.initState();
    _loadCreditCards();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusNode.requestFocus();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_isInitialized) {
      _loadDefaults();
      _isInitialized = true;
    }
  }

  void _loadDefaults() {
    final l10n = AppLocalizations.of(context)!;
    final service = ref.read(personalizationServiceProvider);
    final lastUsed = service.getLastUsed();
    final settings = service.getSettings();

    if (settings.rememberLastUsed) {
      if (lastUsed['category'] != null) {
        setState(() {
          _selectedCategory = lastUsed['category']!;
          _suggestedCategory = lastUsed['category'];
          _suggestedReason = l10n.basedOnLastEntry;
        });
      }
      if (lastUsed['paymentMethod'] != null) {
        final pm = lastUsed['paymentMethod']!;
        setState(() {
          _paymentMethod = pm;
          _suggestedPaymentMethod = pm;
          if (!_paymentMethods.contains(pm)) {
            _paymentMethods.insert(0, pm);
          }
        });
      }
    }

    // Phase 5.2 Time-of-day suggestion (Preview integration)
    if (settings.timeOfDaySuggestions) {
      final todSuggestion =
          service.getSuggestedCategoryForTime(DateTime.now().hour);
      if (todSuggestion != null) {
        setState(() {
          _selectedCategory = todSuggestion;
          _suggestedCategory = todSuggestion;
          _suggestedReason = l10n.basedOnDailyRoutine;
        });
      }
    }
  }

  Future<void> _loadCreditCards() async {
    final repo = ref.read(financialRepositoryProvider);
    final cards = await repo.getCreditCards();
    if (cards.isNotEmpty && mounted) {
      setState(() {
        _creditCardNames = cards.map((c) => c.bank).toSet();
        for (final card in cards) {
          if (!_paymentMethods.contains(card.bank)) {
            _paymentMethods.add(card.bank);
          }
        }
      });
    }
  }

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
    _focusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _onNoteChanged(String value) async {
    final categories = ref
            .read(categoriesProvider('Variable'))
            .asData
            ?.value
            .map((c) => c.name)
            .toList() ??
        const <String>[];
    final parsed = QuickEntryParser.parse(
      value,
      now: DateTime.now(),
      categories: categories,
      paymentMethods: _paymentMethods,
    );

    setState(() {
      _parsed = parsed.hasStructuredData ? parsed : null;

      if (parsed.amount != null &&
          (_amountController.text.isEmpty || _amountFromText)) {
        _amountController.text = _formatParsedAmount(parsed.amount!);
        _amountFromText = true;
      } else if (parsed.amount == null && _amountFromText) {
        _amountController.clear();
        _amountFromText = false;
      }

      if (parsed.date != null) {
        _selectedDate = parsed.date!;
        _dateFromText = true;
      } else if (_dateFromText) {
        _selectedDate = DateTime.now();
        _dateFromText = false;
      }

      if (parsed.category != null) _selectedCategory = parsed.category!;
      if (parsed.paymentMethod != null) _paymentMethod = parsed.paymentMethod;
    });

    // The user's own history beats generic keywords: if a past note like this
    // was filed under a category, prefer that.
    final query = parsed.description.isNotEmpty ? parsed.description : value;
    if (query.length < 3) return;

    final recommended = await ref
        .read(financialRepositoryProvider)
        .getRecommendedCategory(query);
    if (recommended != null && mounted) {
      setState(() {
        _selectedCategory = recommended;
      });
    }
  }

  static String _formatParsedAmount(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

  String _noteForSave(AppLocalizations l10n) {
    final description = _parsed?.description ?? '';
    if (description.isNotEmpty) return description;
    // Text that was only an amount/date ("250 yesterday") has no description.
    if (_noteController.text.trim().isEmpty || _parsed != null) {
      return l10n.quickAddNote;
    }
    return _noteController.text;
  }

  void _pickDate(DateTime date) {
    setState(() {
      _selectedDate = date;
      _dateFromText = false;
    });
  }

  Future<void> _handleSave() async {
    final amount = double.tryParse(_amountController.text);
    if (amount == null || amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context)!.validAmountError)),
      );
      return;
    }

    final l10n = AppLocalizations.of(context)!;
    final result = await ref.read(addTransactionUseCaseProvider).call(
          AddTransactionParams(
            type: 'Variable',
            amount: amount,
            category: _selectedCategory,
            note: _noteForSave(l10n),
            date: _selectedDate.toIso8601String(),
            paymentMethod: _paymentMethod,
          ),
        );

    if (result.isSuccess) {
      final transactionResult = (result as Success<AddTransactionResult>).value;
      final notificationService = ref.read(notificationServiceProvider);

      final warning = transactionResult.budgetWarning;
      String? alertTitle;
      String? alertBody;

      if (warning != null) {
        alertTitle = warning.type == NotificationType.budgetExceeded
            ? l10n.budgetExceededTitle(warning.category)
            : l10n.budgetWarningTitle(warning.category);
        alertBody = warning.type == NotificationType.budgetExceeded
            ? l10n.budgetExceededBody(warning.category)
            : l10n.budgetWarningBody(
                warning.category, warning.percentage.round());
      }

      if (transactionResult.cancelDailyReminder) {
        await notificationService
            .cancelNotification(NotificationService.dailyReminderId);
      }

      if (warning != null && alertTitle != null && alertBody != null) {
        // Generate a stable ID locally
        final id = generateStableHash('${warning.category}_budget_alert');

        await notificationService.showNotification(
          id: id,
          title: alertTitle,
          body: alertBody,
        );
      }

      ref.invalidate(dashboardProvider);
      if (mounted) {
        if (_creditCardNames.contains(_paymentMethod)) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(AppLocalizations.of(context)!
                  .recordedBalanceUpdated(_paymentMethod!)),
              behavior: SnackBarBehavior.floating,
              backgroundColor: Colors.green.shade800,
            ),
          );
        }
        Navigator.pop(context, true);
      }
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(result.failureOrThrow.message)),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colorScheme = Theme.of(context).colorScheme;
    final semantic = Theme.of(context).extension<AppColors>()!;

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: AppleGlassCard(
        borderRadius: 28,
        padding: const EdgeInsets.all(24),
        child: SingleChildScrollView(
          controller: _scrollController,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    l10n.quickAdd,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.5,
                      color: semantic.secondaryText,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if ((_suggestedCategory != null &&
                      _selectedCategory == _suggestedCategory) ||
                  (_suggestedPaymentMethod != null &&
                      _paymentMethod == _suggestedPaymentMethod))
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: semantic.income.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                            color: semantic.income.withValues(alpha: 0.2)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.auto_awesome_rounded,
                              size: 14, color: semantic.income),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              _buildSuggestionText(l10n),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: semantic.income,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(Icons.circle, size: 3, color: semantic.income),
                          const SizedBox(width: 8),
                          GestureDetector(
                            onTap: _jumpToOverride,
                            child: Text(
                              l10n.change,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w900,
                                color: semantic.income,
                                decoration: TextDecoration.underline,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          GestureDetector(
                            onTap: () => _showSuggestionInfo(context),
                            child: Icon(Icons.help_outline_rounded,
                                size: 14, color: semantic.income),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              TextField(
                controller: _amountController,
                focusNode: _focusNode,
                onChanged: (_) => _amountFromText = false,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 48,
                  fontWeight: FontWeight.w900,
                  color: colorScheme.primary,
                ),
                decoration: const InputDecoration(
                  hintText: "0",
                  border: InputBorder.none,
                  prefixText: "", // Could add currency symbol here
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _noteController,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: semantic.secondaryText,
                ),
                decoration: InputDecoration(
                  hintText: l10n.whatWasThisFor,
                  border: InputBorder.none,
                ),
                onChanged: _onNoteChanged,
              ),
              _buildParsedSummary(context, semantic, l10n),
              const SizedBox(height: 12),
              _buildShortcutSuggestion(context, semantic),
              const SizedBox(height: 24),
              _buildPresetsSection(context),
              const SizedBox(height: 24),
              Consumer(
                key: _categoryKey,
                builder: (context, ref, child) {
                  final categoriesAsync =
                      ref.watch(categoriesProvider('Variable'));
                  return categoriesAsync.when(
                    data: (categories) {
                      if (categories.isEmpty) {
                        return TextButton.icon(
                          onPressed: () async {
                            final newCat = await Navigator.push<String>(
                                context,
                                MaterialPageRoute(
                                    builder: (context) =>
                                        const ManageCategoriesScreen(
                                            initialType: 'Variable')));
                            if (newCat != null && mounted) {
                              setState(() => _selectedCategory = newCat);
                            }
                          },
                          icon: const Icon(Icons.add),
                          label: Text(l10n.manageCategories),
                        );
                      }

                      if (_selectedCategory.isEmpty && categories.isNotEmpty) {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted) {
                            setState(() {
                              _selectedCategory = categories.first.name;
                            });
                          }
                        });
                      }

                      return Row(
                        children: [
                          Expanded(
                            child: SizedBox(
                              height: 48,
                              child: ListView.separated(
                                scrollDirection: Axis.horizontal,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 4),
                                itemCount: categories.length,
                                separatorBuilder: (context, index) =>
                                    const SizedBox(width: 10),
                                itemBuilder: (context, index) {
                                  final cat = categories[index].name;
                                  final isSelected = cat == _selectedCategory;
                                  final isSuggested =
                                      cat == _suggestedCategory && isSelected;
                                  return InkWell(
                                    onTap: () =>
                                        setState(() => _selectedCategory = cat),
                                    borderRadius: BorderRadius.circular(16),
                                    child: AnimatedContainer(
                                      duration:
                                          const Duration(milliseconds: 200),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 20),
                                      decoration: BoxDecoration(
                                        gradient: isSelected
                                            ? LinearGradient(
                                                colors: [
                                                  colorScheme.primary,
                                                  colorScheme.primary
                                                      .withValues(alpha: 0.8)
                                                ],
                                                begin: Alignment.topLeft,
                                                end: Alignment.bottomRight,
                                              )
                                            : null,
                                        color: isSelected
                                            ? null
                                            : colorScheme
                                                .surfaceContainerHighest
                                                .withValues(alpha: 0.5),
                                        borderRadius: BorderRadius.circular(16),
                                        border: Border.all(
                                          color: isSelected
                                              ? colorScheme.primary
                                                  .withValues(alpha: 0.2)
                                              : Colors.transparent,
                                        ),
                                        boxShadow: isSelected
                                            ? [
                                                BoxShadow(
                                                  color: colorScheme.primary
                                                      .withValues(alpha: 0.3),
                                                  blurRadius: 8,
                                                  offset: const Offset(0, 4),
                                                )
                                              ]
                                            : [],
                                      ),
                                      child: Center(
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            if (isSelected) ...[
                                              Icon(
                                                  isSuggested
                                                      ? Icons
                                                          .auto_awesome_rounded
                                                      : Icons
                                                          .check_circle_rounded,
                                                  size: 16,
                                                  color: Colors.white),
                                              const SizedBox(width: 8),
                                            ],
                                            Text(
                                              cat,
                                              style: TextStyle(
                                                color: isSelected
                                                    ? Colors.white
                                                    : colorScheme
                                                        .onSurfaceVariant,
                                                fontWeight: isSelected
                                                    ? FontWeight.w800
                                                    : FontWeight.w600,
                                                fontSize: 13,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          IconButton.filledTonal(
                            onPressed: () async {
                              final newCat = await Navigator.push<String>(
                                  context,
                                  MaterialPageRoute(
                                      builder: (context) =>
                                          const ManageCategoriesScreen(
                                              initialType: 'Variable')));
                              if (newCat != null && mounted) {
                                setState(() => _selectedCategory = newCat);
                              }
                            },
                            icon: const Icon(Icons.settings_suggest_rounded,
                                size: 20),
                          ),
                        ],
                      );
                    },
                    loading: () =>
                        const Center(child: CircularProgressIndicator()),
                    error: (err, stack) => Text("Error: $err"),
                  );
                },
              ),
              const SizedBox(height: 24),
              _buildPaymentMethodSection(context, semantic),
              const SizedBox(height: 24),
              _buildDateSection(context, semantic),
              const SizedBox(height: 32),
              Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(
                      color: colorScheme.primary.withValues(alpha: 0.3),
                      blurRadius: 16,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: ElevatedButton(
                  onPressed: _handleSave,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.transparent,
                    shadowColor: Colors.transparent,
                    padding: const EdgeInsets.all(0),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                  ),
                  child: Ink(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          colorScheme.primary,
                          colorScheme.primary.withValues(alpha: 0.85),
                        ],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Container(
                      height: 56,
                      alignment: Alignment.center,
                      child: Text(
                        l10n.saveExpense,
                        style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          letterSpacing: 2.0,
                          fontSize: 16,
                          color: Color(0xFF064E3B), // Dark green for contrast
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// One line under the note showing what the free text was understood as,
  /// or a hint about the syntax while the note is empty.
  Widget _buildParsedSummary(
      BuildContext context, AppColors semantic, AppLocalizations l10n) {
    final parsed = _parsed;
    if (parsed == null) {
      if (_noteController.text.isNotEmpty) return const SizedBox.shrink();
      return Text(
        l10n.quickAddSmartHint,
        key: const Key('quick_add_smart_hint'),
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 12,
          color: semantic.secondaryText.withValues(alpha: 0.8),
        ),
      );
    }

    final parts = <String>[
      if (parsed.amount != null) CurrencyFormatter.format(parsed.amount!),
      if (parsed.category != null) parsed.category!,
      if (parsed.date != null) DateFormat('EEE, d MMM').format(parsed.date!),
      if (parsed.paymentMethod != null) parsed.paymentMethod!,
    ];

    return Semantics(
      liveRegion: true,
      child: Row(
        key: const Key('quick_add_parsed_summary'),
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.auto_awesome_rounded, size: 14, color: semantic.primary),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              parts.join('  ·  '),
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: semantic.primary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildShortcutSuggestion(BuildContext context, AppColors semantic) {
    final l10n = AppLocalizations.of(context)!;
    if (_shortcutSuggestion == null) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: Theme.of(context)
            .colorScheme
            .secondaryContainer
            .withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Icon(Icons.lightbulb_outline_rounded,
              size: 18, color: Theme.of(context).colorScheme.secondary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.saveAsShortcut,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: Theme.of(context).colorScheme.onSecondaryContainer,
                  ),
                ),
                Text(
                  l10n.youLogOften(_shortcutSuggestion!.title),
                  style: TextStyle(
                    fontSize: 11,
                    color: semantic.secondaryText,
                  ),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: () {
              ref.read(personalizationServiceProvider).snoozeSuggestion(
                  'shortcut_${_shortcutSuggestion!.title}|${_shortcutSuggestion!.category}|${_shortcutSuggestion!.amount}');
              setState(() => _shortcutSuggestion = null);
            },
            child: Text(l10n.notNow, style: const TextStyle(fontSize: 11)),
          ),
          const SizedBox(width: 4),
          ElevatedButton(
            onPressed: () {
              ref
                  .read(personalizationServiceProvider)
                  .addPreset(_shortcutSuggestion!);
              setState(() => _shortcutSuggestion = null);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(l10n.shortcutSaved)),
              );
            },
            style: ElevatedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
            child: Text(l10n.save,
                style:
                    const TextStyle(fontSize: 11, fontWeight: FontWeight.w900)),
          ),
        ],
      ),
    );
  }

  Widget _buildPresetsSection(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final service = ref.read(personalizationServiceProvider);
    final presets = service.getPresets();
    final semantic = Theme.of(context).extension<AppColors>()!;

    if (presets.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.presetsLabel,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w900,
            letterSpacing: 1.5,
            color: semantic.secondaryText,
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 44,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: presets.length,
            separatorBuilder: (context, index) => const SizedBox(width: 12),
            itemBuilder: (context, index) {
              final preset = presets[index];
              return ActionChip(
                label: Text(
                    "${preset.title} · ${CurrencyFormatter.format(preset.amount, compact: false)}"),
                onPressed: () {
                  _amountController.text = preset.amount.toString();
                  _noteController.text = preset.note ?? preset.title;
                  setState(() {
                    _selectedCategory = preset.category;
                    _paymentMethod = preset.paymentMethod;
                  });
                },
                backgroundColor: Theme.of(context)
                    .colorScheme
                    .surfaceContainerHighest
                    .withValues(alpha: 0.3),
                side: BorderSide.none,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
                labelStyle:
                    const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildPaymentMethodSection(BuildContext context, AppColors semantic) {
    final l10n = AppLocalizations.of(context)!;
    final colorScheme = Theme.of(context).colorScheme;

    return Column(
      key: _paymentKey,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.paymentMethodLabel,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w900,
            letterSpacing: 1.5,
            color: semantic.secondaryText,
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 38,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            children: _paymentMethods.map((method) {
              final isSelected = _paymentMethod == method;
              final isSuggested =
                  _suggestedPaymentMethod == method && isSelected;

              return Padding(
                padding: const EdgeInsets.only(right: 10),
                child: InkWell(
                  onTap: () => setState(() => _paymentMethod = method),
                  borderRadius: BorderRadius.circular(12),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? colorScheme.primary.withValues(alpha: 0.1)
                          : colorScheme.surfaceContainerHighest
                              .withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isSelected
                            ? colorScheme.primary
                            : Colors.transparent,
                        width: 1.5,
                      ),
                    ),
                    child: Center(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_creditCardNames.contains(method)) ...[
                            Icon(Icons.credit_card_rounded,
                                size: 12,
                                color: isSelected
                                    ? colorScheme.primary
                                    : colorScheme.onSurfaceVariant),
                            const SizedBox(width: 6),
                          ] else if (isSuggested) ...[
                            Icon(Icons.auto_awesome_rounded,
                                size: 12, color: colorScheme.primary),
                            const SizedBox(width: 6),
                          ],
                          Text(
                            _getPaymentMethodDisplay(method, l10n),
                            style: TextStyle(
                              color: isSelected
                                  ? colorScheme.primary
                                  : colorScheme.onSurfaceVariant,
                              fontWeight: isSelected
                                  ? FontWeight.w800
                                  : FontWeight.w600,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
      ],
    );
  }

  String _buildSuggestionText(AppLocalizations l10n) {
    final catSuggested =
        _suggestedCategory != null && _selectedCategory == _suggestedCategory;
    final paySuggested = _suggestedPaymentMethod != null &&
        _paymentMethod == _suggestedPaymentMethod;

    if (!catSuggested && !paySuggested) return "";

    if (catSuggested && paySuggested) {
      return "${l10n.suggestedLabel}: $_selectedCategory & ${_getPaymentMethodDisplay(_paymentMethod!, l10n)} · ${_suggestedReason ?? l10n.dailyPattern}";
    }

    if (catSuggested) {
      return "${l10n.suggestedLabel}: $_selectedCategory · $_suggestedReason";
    }

    return "${l10n.suggestedLabel}: ${_getPaymentMethodDisplay(_paymentMethod!, l10n)} · ${l10n.basedOnLastRecord}";
  }

  String _getPaymentMethodDisplay(String method, AppLocalizations l10n) {
    switch (method) {
      case 'Cash':
        return l10n.cash;
      case 'UPI':
        return l10n.upi;
      case 'Net Banking':
        return l10n.netBanking;
      case 'Generic Card':
        return l10n.genericCard;
      default:
        return method;
    }
  }

  void _jumpToOverride() {
    final catSuggested =
        _suggestedCategory != null && _selectedCategory == _suggestedCategory;
    final targetKey = catSuggested ? _categoryKey : _paymentKey;

    final context = targetKey.currentContext;
    if (context != null) {
      Scrollable.ensureVisible(
        context,
        duration: const Duration(milliseconds: 500),
        curve: Curves.easeInOut,
      );
    }
  }

  void _showSuggestionInfo(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(AppLocalizations.of(context)!.transparencyCheck),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(AppLocalizations.of(context)!.prefilledNotice,
                style:
                    const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
            const SizedBox(height: 16),
            if (_suggestedCategory != null &&
                _selectedCategory == _suggestedCategory)
              _buildInfoRow(
                  Icons.category_rounded,
                  AppLocalizations.of(context)!.categoryLabel,
                  _suggestedReason!),
            if (_suggestedPaymentMethod != null &&
                _paymentMethod == _suggestedPaymentMethod)
              _buildInfoRow(
                  Icons.payment_rounded,
                  AppLocalizations.of(context)!.paymentLabel,
                  AppLocalizations.of(context)!.basedOnLastRecord),
            const SizedBox(height: 12),
            Text(
              AppLocalizations.of(context)!.localDataNotice,
              style: const TextStyle(fontSize: 11, fontStyle: FontStyle.italic),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(AppLocalizations.of(context)!.gotIt)),
        ],
      ),
    );
  }

  Widget _buildInfoRow(IconData icon, String label, String reason) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: const TextStyle(
                        fontWeight: FontWeight.w800, fontSize: 12)),
                Text(reason, style: const TextStyle(fontSize: 11)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDateSection(BuildContext context, AppColors semantic) {
    // l10n is defined but if unused, I'll keep it for future use or remove if strict
    final l10n = AppLocalizations.of(context)!;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final curDate =
        DateTime(_selectedDate.year, _selectedDate.month, _selectedDate.day);

    final isToday = curDate.isAtSameMomentAs(today);
    final isYesterday = curDate.isAtSameMomentAs(yesterday);
    final isOther = !isToday && !isYesterday;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.dateLabel,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w900,
            letterSpacing: 1.5,
            color: semantic.secondaryText,
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            _buildDateChip(
              label: l10n.today,
              isSelected: isToday,
              onTap: () => _pickDate(DateTime.now()),
            ),
            _buildDateChip(
              label: l10n.yesterdayLabel,
              isSelected: isYesterday,
              onTap: () =>
                  _pickDate(DateTime.now().subtract(const Duration(days: 1))),
            ),
            _buildDateChip(
              label: isOther
                  ? DateFormat('MMM d').format(_selectedDate)
                  : l10n.otherLabel,
              isSelected: isOther,
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: _selectedDate,
                  firstDate: DateTime(2000),
                  lastDate: DateTime.now(),
                );
                if (picked != null) {
                  _pickDate(picked);
                }
              },
              icon: Icons.calendar_month_rounded,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildDateChip({
    required String label,
    required bool isSelected,
    required VoidCallback onTap,
    IconData? icon,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected
              ? colorScheme.primary.withValues(alpha: 0.1)
              : colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? colorScheme.primary : Colors.transparent,
            width: 1.5,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon,
                  size: 14,
                  color: isSelected
                      ? colorScheme.primary
                      : colorScheme.onSurfaceVariant),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: TextStyle(
                color: isSelected
                    ? colorScheme.primary
                    : colorScheme.onSurfaceVariant,
                fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
