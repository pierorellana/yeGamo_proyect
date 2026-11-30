import 'package:flutter/foundation.dart';

import '../models/commute_models.dart';
import '../services/commutes_repository.dart';

class CommutesViewModel extends ChangeNotifier {
  CommutesViewModel(this._repository);

  final CommutesRepository _repository;
  CommutesState _state = const CommutesState();
  bool _loading = false;

  CommutesState get state => _state;
  bool get loading => _loading;

  Future<void> load() async {
    if (_loading) return;
    _loading = true;
    notifyListeners();
    final items = await _repository.list();
    _state = CommutesState(items: items, suggestions: _state.suggestions);
    _loading = false;
    notifyListeners();
    await _loadSuggestions();
  }

  Future<void> _loadSuggestions() async {
    final suggestions = await _repository.suggestions();
    _state = CommutesState(items: _state.items, suggestions: suggestions, message: _state.message);
    notifyListeners();
  }

  /// «Ahora no»: se oculta al instante y el descarte se guarda en el servidor.
  Future<void> dismissSuggestion(CommuteSuggestion suggestion) async {
    _state = CommutesState(
      items: _state.items,
      suggestions: _state.suggestions.where((s) => s != suggestion).toList(),
    );
    notifyListeners();
    final saved = await _repository.dismissSuggestion(suggestion);
    if (!saved) {
      _state = CommutesState(
        items: _state.items,
        suggestions: _state.suggestions,
        message: 'No se pudo guardar el descarte; volverá a aparecer.',
      );
      notifyListeners();
    }
  }

  Future<void> save(CommuteRoutine routine) async {
    _loading = true;
    notifyListeners();
    final result = await _repository.save(routine);
    _state = CommutesState(items: result.items, suggestions: _state.suggestions, message: result.error?.message ?? result.notice);
    _loading = false;
    notifyListeners();
    // La rutina recién creada ya cubre el trayecto sugerido.
    await _loadSuggestions();
  }

  Future<void> toggle(CommuteRoutine routine) async {
    _loading = true;
    notifyListeners();
    final result = await _repository.setPaused(routine, !routine.isPaused);
    _state = CommutesState(items: result.items, suggestions: _state.suggestions, message: result.error?.message ?? result.notice);
    _loading = false;
    notifyListeners();
  }

  Future<void> remove(String id) async {
    _loading = true;
    notifyListeners();
    final result = await _repository.remove(id);
    _state = CommutesState(items: result.items, suggestions: _state.suggestions, message: result.error?.message ?? result.notice);
    _loading = false;
    notifyListeners();
  }
}
