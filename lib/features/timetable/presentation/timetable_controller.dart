import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/timetable_repository.dart';
import '../domain/course_model.dart';

class TimetableState {
  const TimetableState({
    required this.courses,
    required this.semesterStart,
    required this.selectedWeek,
    required this.jwUrl,
    this.isLoading = false,
  });

  final List<Course> courses;
  final DateTime semesterStart;
  final int selectedWeek;
  final String jwUrl;
  final bool isLoading;

  int get currentWeek =>
      SemesterCalendar.computeWeekNumber(semesterStart, DateTime.now());

  List<Course> coursesForDay(int weekday, {int? week}) {
    final targetWeek = week ?? currentWeek;
    if (targetWeek < 1 || targetWeek > 25) return const [];
    final list = courses
        .where((c) => c.weekday == weekday && c.isActiveInWeek(targetWeek))
        .toList()
      ..sort((a, b) => a.startSection.compareTo(b.startSection));
    return list;
  }

  TimetableState copyWith({
    List<Course>? courses,
    DateTime? semesterStart,
    int? selectedWeek,
    String? jwUrl,
    bool? isLoading,
  }) {
    return TimetableState(
      courses: courses ?? this.courses,
      semesterStart: semesterStart ?? this.semesterStart,
      selectedWeek: selectedWeek ?? this.selectedWeek,
      jwUrl: jwUrl ?? this.jwUrl,
      isLoading: isLoading ?? this.isLoading,
    );
  }
}

class TimetableNotifier extends Notifier<TimetableState> {
  final _repo = TimetableRepository();

  @override
  TimetableState build() {
    final now = DateTime.now();
    final initialStart = SemesterCalendar.defaultSemesterStart(now);
    _init();
    return TimetableState(
      courses: const [],
      semesterStart: initialStart,
      selectedWeek: SemesterCalendar.computeWeekNumber(initialStart, now),
      jwUrl: TimetableRepository.defaultJwUrl,
      isLoading: true,
    );
  }

  Future<void> _init() async {
    final courses = await _repo.loadCourses();
    final start = await _repo.loadSemesterStart();
    final jwUrl = await _repo.loadJwUrl();
    state = state.copyWith(
      courses: courses,
      semesterStart: start,
      selectedWeek: SemesterCalendar.computeWeekNumber(start, DateTime.now()),
      jwUrl: jwUrl,
      isLoading: false,
    );
  }

  void setSelectedWeek(int week) {
    state = state.copyWith(selectedWeek: week.clamp(1, 25));
  }

  Future<void> addOrUpdateCourse(Course course) async {
    final exists = state.courses.any((c) => c.id == course.id);
    final updated = exists
        ? state.courses.map((c) => c.id == course.id ? course : c).toList()
        : [...state.courses, course];
    state = state.copyWith(courses: updated);
    await _repo.saveCourses(updated);
  }

  Future<void> deleteCourse(String id) async {
    final updated = state.courses.where((c) => c.id != id).toList();
    state = state.copyWith(courses: updated);
    await _repo.saveCourses(updated);
  }

  Future<void> replaceAllCourses(List<Course> imported) async {
    state = state.copyWith(courses: imported);
    await _repo.saveCourses(imported);
  }

  Future<void> updateSemesterStart(DateTime date) async {
    state = state.copyWith(
      semesterStart: date,
      selectedWeek: SemesterCalendar.computeWeekNumber(date, DateTime.now()),
    );
    await _repo.saveSemesterStart(date);
  }

  Future<void> updateJwUrl(String url) async {
    state = state.copyWith(jwUrl: url.trim());
    await _repo.saveJwUrl(url);
  }
}

final timetableProvider =
    NotifierProvider<TimetableNotifier, TimetableState>(TimetableNotifier.new);
