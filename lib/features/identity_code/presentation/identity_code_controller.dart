import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../domain/code_entry.dart';

class IdentityCodeState {
  const IdentityCodeState({
    required this.entries,
    required this.selectedIndex,
    required this.lastRefreshedAt,
  });

  final List<IdentityCodeEntry> entries;
  final int selectedIndex;
  final DateTime lastRefreshedAt;

  IdentityCodeEntry get current => entries[selectedIndex.clamp(0, entries.length - 1)];

  IdentityCodeState copyWith({
    List<IdentityCodeEntry>? entries,
    int? selectedIndex,
    DateTime? lastRefreshedAt,
  }) {
    return IdentityCodeState(
      entries: entries ?? this.entries,
      selectedIndex: selectedIndex ?? this.selectedIndex,
      lastRefreshedAt: lastRefreshedAt ?? this.lastRefreshedAt,
    );
  }
}

class IdentityCodeNotifier extends Notifier<IdentityCodeState> {
  static const _storageKey = 'sgu_box_identity_codes_v1';

  @override
  IdentityCodeState build() {
    _load();
    return IdentityCodeState(
      entries: IdentityCodeEntry.defaults(),
      selectedIndex: 0,
      lastRefreshedAt: DateTime.now(),
    );
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = IdentityCodeEntry.decodeList(raw);
      if (decoded.isNotEmpty) {
        state = state.copyWith(entries: decoded);
      }
    } catch (_) {
      // 忽略损坏缓存，保持默认值
    }
  }

  void selectIndex(int index) {
    state = state.copyWith(selectedIndex: index.clamp(0, state.entries.length - 1));
  }

  void markRefreshed() {
    state = state.copyWith(lastRefreshedAt: DateTime.now());
  }

  Future<void> updateEntry(IdentityCodeEntry updatedEntry) async {
    final updated = state.entries
        .map((e) => e.platform == updatedEntry.platform ? updatedEntry : e)
        .toList();
    state = state.copyWith(entries: updated, lastRefreshedAt: DateTime.now());
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_storageKey, IdentityCodeEntry.encodeList(updated));
  }
}

final identityCodeProvider =
    NotifierProvider<IdentityCodeNotifier, IdentityCodeState>(
  IdentityCodeNotifier.new,
);
