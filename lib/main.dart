import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const supabaseUrl = 'https://wbebplwsvmqwwfyzsgvj.supabase.co';
const supabasePublishableKey = 'sb_publishable_vVEgzMqMsmrPKtgq6nh6LA_3UuD_fiW';
final supabase = Supabase.instance.client;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Supabase.initialize(url: supabaseUrl, publishableKey: supabasePublishableKey);
  runApp(const OrenSchoolApp());
}

class OrenSchoolApp extends StatelessWidget {
  const OrenSchoolApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'OrenSchool',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF315CDB)),
          scaffoldBackgroundColor: const Color(0xFFF6F7FB),
          cardTheme: CardThemeData(
            elevation: 0,
            color: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            margin: EdgeInsets.zero,
          ),
          inputDecorationTheme: InputDecorationTheme(
            filled: true,
            fillColor: const Color(0xFFF5F6FA),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
          ),
        ),
        home: const AuthGate(),
      );
}

class AuthGate extends StatelessWidget {
  const AuthGate({super.key});
  @override
  Widget build(BuildContext context) => StreamBuilder<AuthState>(
        stream: supabase.auth.onAuthStateChange,
        builder: (context, snapshot) {
          if (supabase.auth.currentSession == null) return const LoginPage();
          return const HomeShell();
        },
      );
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _name = TextEditingController();
  bool _register = false;
  bool _busy = false;
  String? _error;

  Future<void> _submit() async {
    setState(() { _busy = true; _error = null; });
    try {
      if (_register) {
        await supabase.auth.signUp(
          email: _email.text.trim(),
          password: _password.text,
          data: {'full_name': _name.text.trim()},
        );
        if (mounted) _message('Аккаунт создан. Если включено подтверждение email, проверь почту.');
      } else {
        await supabase.auth.signInWithPassword(email: _email.text.trim(), password: _password.text);
      }
    } on AuthException catch (e) {
      setState(() => _error = e.message);
    } catch (e) {
      setState(() => _error = 'Не удалось выполнить вход. Проверь подключение.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String value) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));

  @override
  void dispose() { _email.dispose(); _password.dispose(); _name.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 430),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Container(
                    height: 76, width: 76,
                    decoration: BoxDecoration(color: Theme.of(context).colorScheme.primary, borderRadius: BorderRadius.circular(24)),
                    child: const Icon(Icons.school_rounded, color: Colors.white, size: 40),
                  ),
                  const SizedBox(height: 24),
                  const Text('OrenSchool', style: TextStyle(fontSize: 32, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  Text(_register ? 'Создай аккаунт школьного дневника' : 'Войди в свой школьный дневник', style: TextStyle(color: Colors.grey.shade700)),
                  const SizedBox(height: 28),
                  if (_register) ...[
                    TextField(controller: _name, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Имя и фамилия')),
                    const SizedBox(height: 12),
                  ],
                  TextField(controller: _email, keyboardType: TextInputType.emailAddress, decoration: const InputDecoration(labelText: 'Электронная почта')),
                  const SizedBox(height: 12),
                  TextField(controller: _password, obscureText: true, decoration: const InputDecoration(labelText: 'Пароль')),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                  ],
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: Padding(padding: const EdgeInsets.all(13), child: Text(_busy ? 'Подожди…' : (_register ? 'Создать аккаунт' : 'Войти'))),
                  ),
                  TextButton(onPressed: _busy ? null : () => setState(() { _register = !_register; _error = null; }), child: Text(_register ? 'Уже есть аккаунт? Войти' : 'Нет аккаунта? Зарегистрироваться')),
                ]),
              ),
            ),
          ),
        ),
      );
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;
  int _weekday = DateTime.now().weekday;
  bool _loading = true;
  String? _loadError;
  Map<String, dynamic>? _profile;
  List<Map<String, dynamic>> _classes = [];
  String? _classId;
  String _className = '';

  final _titles = const ['Расписание', 'Оценки', 'Домашние задания', 'Посещаемость', 'Профиль'];
  String get _role => (_profile?['role'] ?? 'student').toString();
  String get _userId => supabase.auth.currentUser!.id;
  String? get _schoolId => _profile?['school_id']?.toString();
  bool get _canManage => _role == 'teacher' || _role == 'administrator';

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    setState(() { _loading = true; _loadError = null; });
    try {
      final profile = await supabase.from('profiles').select().eq('id', _userId).single();
      final role = profile['role'] as String? ?? 'student';
      final schoolId = profile['school_id']?.toString();
      List<Map<String, dynamic>> classes = [];
      if (schoolId != null && role == 'administrator') {
        final rows = await supabase.from('classes').select('id,name').eq('school_id', schoolId).order('name');
        classes = List<Map<String, dynamic>>.from(rows);
      } else {
        final rows = await supabase.from('class_memberships').select('class_id,classes(id,name)').eq('user_id', _userId);
        for (final row in rows) {
          final c = row['classes'];
          if (c is Map<String, dynamic>) classes.add(c);
        }
      }
      if (!mounted) return;
      setState(() {
        _profile = Map<String, dynamic>.from(profile);
        _classes = classes;
        if (_classId == null || !classes.any((c) => c['id'].toString() == _classId)) {
          _classId = classes.isEmpty ? null : classes.first['id'].toString();
        }
        _className = classes.isEmpty ? '' : classes.firstWhere((c) => c['id'].toString() == _classId, orElse: () => <String, dynamic>{})['name']?.toString() ?? '';
        _loading = false;
      });
    } catch (e) {
      if (mounted) setState(() { _loadError = 'Не удалось загрузить профиль. Попробуй обновить экран.'; _loading = false; });
    }
  }

  Future<List<Map<String, dynamic>>> _rows() async {
    if (_classId == null) return [];
    dynamic result;
    if (_tab == 0) {
      result = await supabase.from('lessons').select('id,weekday,lesson_number,starts_at,ends_at,room,subjects(name),profiles!lessons_teacher_id_fkey(full_name)').eq('class_id', _classId!).eq('weekday', _weekday).order('lesson_number');
    } else if (_tab == 1) {
      var q = supabase.from('grades').select('id,grade_value,grade_type,graded_on,comment,subjects(name),profiles!grades_student_id_fkey(full_name)').eq('class_id', _classId!);
      if (_role == 'student') q = q.eq('student_id', _userId);
      result = await q.order('graded_on', ascending: false).limit(100);
    } else if (_tab == 2) {
      result = await supabase.from('homework').select('id,description,due_date,subjects(name)').eq('class_id', _classId!).order('due_date', ascending: true).limit(100);
    } else {
      var q = supabase.from('attendance').select('id,lesson_date,status,comment,profiles!attendance_student_id_fkey(full_name)').eq('class_id', _classId!);
      if (_role == 'student') q = q.eq('student_id', _userId);
      result = await q.order('lesson_date', ascending: false).limit(100);
    }
    return List<Map<String, dynamic>>.from(result);
  }

  String _roleLabel(String role) => switch (role) { 'administrator' => 'Администратор', 'teacher' => 'Учитель', _ => 'Ученик' };
  String _weekdayLabel(int day) => const ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'][day - 1];
  String _date(dynamic value) {
    if (value == null) return '';
    final s = value.toString();
    final p = s.split('-');
    return p.length == 3 ? '${p[2]}.${p[1]}.${p[0]}' : s;
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_loadError != null) return Scaffold(body: Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [Text(_loadError!), const SizedBox(height: 12), FilledButton(onPressed: _load, child: const Text('Повторить'))])));
    final notAssigned = _schoolId == null || (_role != 'administrator' && _classes.isEmpty);
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_titles[_tab], style: const TextStyle(fontWeight: FontWeight.w800)),
          Text(_className.isEmpty ? 'OrenSchool' : _className, style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
        ]),
        actions: [
          if (_classes.length > 1)
            PopupMenuButton<String>(
              icon: const Icon(Icons.swap_horiz_rounded),
              onSelected: (id) => setState(() { _classId = id; _className = _classes.firstWhere((c) => c['id'].toString() == id)['name'].toString(); }),
              itemBuilder: (_) => _classes.map((c) => PopupMenuItem(value: c['id'].toString(), child: Text(c['name'].toString()))).toList(),
            ),
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded)),
        ],
      ),
      body: notAssigned
          ? _Unassigned(role: _role, onRefresh: _load)
          : _tab == 4 ? _ProfileView(profile: _profile!, onSignOut: () async => supabase.auth.signOut(), onRefresh: _load)
          : _tab == 0 ? _buildTimetable()
          : _buildList(),
      floatingActionButton: _canManage && _tab >= 1 && _tab <= 3 && _classId != null
          ? FloatingActionButton.extended(onPressed: _addRecord, icon: const Icon(Icons.add), label: Text(_tab == 1 ? 'Оценка' : _tab == 2 ? 'Задание' : 'Отметить'))
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (v) => setState(() => _tab = v),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.calendar_month_outlined), selectedIcon: Icon(Icons.calendar_month), label: 'Дни'),
          NavigationDestination(icon: Icon(Icons.grade_outlined), selectedIcon: Icon(Icons.grade), label: 'Оценки'),
          NavigationDestination(icon: Icon(Icons.menu_book_outlined), selectedIcon: Icon(Icons.menu_book), label: 'ДЗ'),
          NavigationDestination(icon: Icon(Icons.fact_check_outlined), selectedIcon: Icon(Icons.fact_check), label: 'Учёт'),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Профиль'),
        ],
      ),
    );
  }

  Widget _buildTimetable() => Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(12, 4, 12, 10), child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: List.generate(7, (i) => ChoiceChip(label: Text(_weekdayLabel(i + 1)), selected: _weekday == i + 1, onSelected: (_) => setState(() => _weekday = i + 1)))),
        Expanded(child: FutureBuilder<List<Map<String, dynamic>>>(future: _rows(), builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) return const Center(child: CircularProgressIndicator());
          if (snapshot.hasError) return _ErrorState(onRetry: () => setState(() {}));
          final rows = snapshot.data ?? [];
          if (rows.isEmpty) return const _EmptyState(icon: Icons.event_busy_outlined, title: 'Уроков пока нет', subtitle: 'Расписание появится здесь, когда школа его добавит.');
          return ListView.separated(padding: const EdgeInsets.all(16), itemCount: rows.length, separatorBuilder: (_, __) => const SizedBox(height: 10), itemBuilder: (context, i) {
            final r = rows[i]; final subject = (r['subjects'] as Map?)?['name']?.toString() ?? 'Предмет'; final teacher = (r['profiles'] as Map?)?['full_name']?.toString() ?? '';
            return Card(child: ListTile(leading: CircleAvatar(child: Text('${r['lesson_number']}')), title: Text(subject, style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text('${r['starts_at'] ?? '—'}${teacher.isEmpty ? '' : ' · $teacher'}'), trailing: Text(r['room']?.toString().isNotEmpty == true ? 'Каб. ${r['room']}' : '')));
          });
        }))
      ]);

  Widget _buildList() => FutureBuilder<List<Map<String, dynamic>>>(future: _rows(), builder: (context, snapshot) {
    if (snapshot.connectionState == ConnectionState.waiting) return const Center(child: CircularProgressIndicator());
    if (snapshot.hasError) return _ErrorState(onRetry: () => setState(() {}));
    final rows = snapshot.data ?? [];
    if (rows.isEmpty) return _EmptyState(icon: _tab == 1 ? Icons.grade_outlined : _tab == 2 ? Icons.menu_book_outlined : Icons.fact_check_outlined, title: 'Пока нет записей', subtitle: _canManage ? 'Добавь первую запись с помощью кнопки внизу.' : 'Записи появятся здесь после обновления журнала.');
    return ListView.separated(padding: const EdgeInsets.all(16), itemCount: rows.length, separatorBuilder: (_, __) => const SizedBox(height: 10), itemBuilder: (context, i) {
      final r = rows[i];
      if (_tab == 1) {
        final subject = (r['subjects'] as Map?)?['name']?.toString() ?? 'Предмет';
        final student = (r['profiles'] as Map?)?['full_name']?.toString() ?? '';
        return Card(child: ListTile(leading: CircleAvatar(backgroundColor: const Color(0xFFE9EEFF), child: Text('${r['grade_value']}', style: const TextStyle(fontWeight: FontWeight.bold))), title: Text(subject, style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text('${r['grade_type'] ?? ''}${student.isEmpty ? '' : ' · $student'}'), trailing: Text(_date(r['graded_on']))));
      }
      if (_tab == 2) {
        final subject = (r['subjects'] as Map?)?['name']?.toString() ?? 'Предмет';
        return Card(child: ListTile(leading: const CircleAvatar(child: Icon(Icons.menu_book_outlined)), title: Text(subject, style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text(r['description']?.toString() ?? ''), trailing: Text(_date(r['due_date']))));
      }
      final student = (r['profiles'] as Map?)?['full_name']?.toString() ?? '';
      final status = switch (r['status']) { 'present' => 'Присутствовал', 'absent' => 'Отсутствовал', 'late' => 'Опоздал', _ => 'Уважительная причина' };
      return Card(child: ListTile(leading: const CircleAvatar(child: Icon(Icons.fact_check_outlined)), title: Text(student.isEmpty ? status : student, style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text(status), trailing: Text(_date(r['lesson_date']))));
    });
  });

  Future<void> _addRecord() async {
    try {
      final schoolId = _schoolId;
      if (schoolId == null) return;
      final subjectRows = await supabase.from('subjects').select('id,name').eq('school_id', schoolId).order('name');
      final memberRows = await supabase.from('class_memberships').select('user_id').eq('class_id', _classId!).eq('membership_role', 'student');
      final ids = memberRows.map((e) => e['user_id'].toString()).toList();
      final students = ids.isEmpty ? <Map<String, dynamic>>[] : List<Map<String, dynamic>>.from(await supabase.from('profiles').select('id,full_name').inFilter('id', ids).order('full_name'));
      if (!mounted) return;
      if (_tab == 1) await _addGrade(subjectRows, students);
      if (_tab == 2) await _addHomework(subjectRows);
      if (_tab == 3) await _addAttendance(students);
      if (mounted) setState(() {});
    } catch (e) { if (mounted) _snack('Не удалось открыть форму. Проверь настройки школы.'); }
  }

  Future<void> _addGrade(List<dynamic> subjects, List<Map<String, dynamic>> students) async {
    if (subjects.isEmpty || students.isEmpty) { _snack('Сначала добавь предметы и учеников в класс.'); return; }
    String studentId = students.first['id'].toString(); String subjectId = subjects.first['id'].toString();
    final grade = TextEditingController(); final kind = TextEditingController(text: 'Классная работа');
    final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(
      title: const Text('Новая оценка'), content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        DropdownButtonFormField<String>(value: studentId, isExpanded: true, decoration: const InputDecoration(labelText: 'Ученик'), items: students.map((s) => DropdownMenuItem(value: s['id'].toString(), child: Text(s['full_name']?.toString().isNotEmpty == true ? s['full_name'].toString() : 'Ученик'))).toList(), onChanged: (v) => setD(() => studentId = v!)),
        const SizedBox(height: 10), DropdownButtonFormField<String>(value: subjectId, isExpanded: true, decoration: const InputDecoration(labelText: 'Предмет'), items: subjects.map((s) => DropdownMenuItem(value: s['id'].toString(), child: Text(s['name'].toString()))).toList(), onChanged: (v) => setD(() => subjectId = v!)),
        const SizedBox(height: 10), TextField(controller: grade, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Оценка (1–100)')),
        const SizedBox(height: 10), TextField(controller: kind, decoration: const InputDecoration(labelText: 'Тип работы')),
      ])), actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Сохранить'))],
    )));
    if (ok == true) {
      final value = double.tryParse(grade.text.replaceAll(',', '.'));
      if (value == null || value < 1 || value > 100) { _snack('Введи оценку от 1 до 100.'); return; }
      await supabase.from('grades').insert({'class_id': _classId, 'student_id': studentId, 'subject_id': subjectId, 'teacher_id': _userId, 'grade_value': value, 'grade_type': kind.text.trim().isEmpty ? 'Классная работа' : kind.text.trim()});
    }
    grade.dispose(); kind.dispose();
  }

  Future<void> _addHomework(List<dynamic> subjects) async {
    if (subjects.isEmpty) { _snack('Сначала добавь предметы в школу.'); return; }
    String subjectId = subjects.first['id'].toString(); final desc = TextEditingController(); DateTime due = DateTime.now().add(const Duration(days: 1));
    final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(
      title: const Text('Домашнее задание'), content: Column(mainAxisSize: MainAxisSize.min, children: [
        DropdownButtonFormField<String>(value: subjectId, isExpanded: true, decoration: const InputDecoration(labelText: 'Предмет'), items: subjects.map((s) => DropdownMenuItem(value: s['id'].toString(), child: Text(s['name'].toString()))).toList(), onChanged: (v) => setD(() => subjectId = v!)),
        const SizedBox(height: 10), TextField(controller: desc, maxLines: 3, decoration: const InputDecoration(labelText: 'Что задать?')),
        const SizedBox(height: 10), Row(children: [Expanded(child: Text('Срок: ${_date(due.toIso8601String().substring(0, 10))}')), TextButton(onPressed: () async { final d = await showDatePicker(context: ctx, initialDate: due, firstDate: DateTime.now().subtract(const Duration(days: 1)), lastDate: DateTime.now().add(const Duration(days: 365))); if (d != null) setD(() => due = d); }, child: const Text('Выбрать'))]),
      ]), actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Сохранить'))],
    )));
    if (ok == true && desc.text.trim().isNotEmpty) await supabase.from('homework').insert({'class_id': _classId, 'subject_id': subjectId, 'teacher_id': _userId, 'description': desc.text.trim(), 'due_date': due.toIso8601String().substring(0, 10)});
    desc.dispose();
  }

  Future<void> _addAttendance(List<Map<String, dynamic>> students) async {
    if (students.isEmpty) { _snack('В этом классе пока нет учеников.'); return; }
    String studentId = students.first['id'].toString(); String status = 'present'; DateTime day = DateTime.now();
    final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(
      title: const Text('Посещаемость'), content: Column(mainAxisSize: MainAxisSize.min, children: [
        DropdownButtonFormField<String>(value: studentId, isExpanded: true, decoration: const InputDecoration(labelText: 'Ученик'), items: students.map((s) => DropdownMenuItem(value: s['id'].toString(), child: Text(s['full_name']?.toString().isNotEmpty == true ? s['full_name'].toString() : 'Ученик'))).toList(), onChanged: (v) => setD(() => studentId = v!)),
        const SizedBox(height: 10), DropdownButtonFormField<String>(value: status, decoration: const InputDecoration(labelText: 'Статус'), items: const [DropdownMenuItem(value: 'present', child: Text('Присутствует')), DropdownMenuItem(value: 'absent', child: Text('Отсутствует')), DropdownMenuItem(value: 'late', child: Text('Опоздал')), DropdownMenuItem(value: 'excused', child: Text('Уважительная причина'))], onChanged: (v) => setD(() => status = v!)),
        const SizedBox(height: 10), Row(children: [Expanded(child: Text('Дата: ${_date(day.toIso8601String().substring(0, 10))}')), TextButton(onPressed: () async { final d = await showDatePicker(context: ctx, initialDate: day, firstDate: DateTime.now().subtract(const Duration(days: 365)), lastDate: DateTime.now().add(const Duration(days: 1))); if (d != null) setD(() => day = d); }, child: const Text('Выбрать'))]),
      ]), actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Сохранить'))],
    )));
    if (ok == true) await supabase.from('attendance').upsert({'class_id': _classId, 'student_id': studentId, 'lesson_date': day.toIso8601String().substring(0, 10), 'status': status, 'marked_by': _userId}, onConflict: 'class_id,student_id,lesson_date');
  }

  void _snack(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
}

class _Unassigned extends StatelessWidget {
  const _Unassigned({required this.role, required this.onRefresh});
  final String role; final VoidCallback onRefresh;
  @override
  Widget build(BuildContext context) => Center(child: Padding(padding: const EdgeInsets.all(28), child: Column(mainAxisSize: MainAxisSize.min, children: [
    const Icon(Icons.school_outlined, size: 58, color: Color(0xFF315CDB)), const SizedBox(height: 18),
    const Text('Аккаунт ещё не привязан к школе', textAlign: TextAlign.center, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
    const SizedBox(height: 8), const Text('Попроси администратора OrenSchool добавить твой аккаунт в школу и назначить класс. После этого нажми «Обновить».', textAlign: TextAlign.center),
    const SizedBox(height: 18), FilledButton.icon(onPressed: onRefresh, icon: const Icon(Icons.refresh), label: const Text('Обновить')),
  ])));
}

class _ProfileView extends StatelessWidget {
  const _ProfileView({required this.profile, required this.onSignOut, required this.onRefresh});
  final Map<String, dynamic> profile; final VoidCallback onRefresh; final Future<void> Function() onSignOut;
  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(16), children: [
    Card(child: Padding(padding: const EdgeInsets.all(20), child: Column(children: [
      const CircleAvatar(radius: 34, child: Icon(Icons.person, size: 36)), const SizedBox(height: 12),
      Text(profile['full_name']?.toString().isNotEmpty == true ? profile['full_name'].toString() : 'Пользователь', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
      const SizedBox(height: 4), Text(switch (profile['role']) { 'administrator' => 'Администратор', 'teacher' => 'Учитель', _ => 'Ученик' }, style: TextStyle(color: Colors.grey.shade600)),
      const SizedBox(height: 18), const Divider(),
      ListTile(leading: const Icon(Icons.email_outlined), title: const Text('Электронная почта'), subtitle: Text(supabase.auth.currentUser?.email ?? '')),
      ListTile(leading: const Icon(Icons.school_outlined), title: const Text('Школа'), subtitle: Text(profile['school_id'] == null ? 'Не назначена' : 'Аккаунт привязан')),
    ]))),
    const SizedBox(height: 12), OutlinedButton.icon(onPressed: onRefresh, icon: const Icon(Icons.refresh), label: const Text('Обновить профиль')),
    const SizedBox(height: 8), FilledButton.tonalIcon(onPressed: onSignOut, icon: const Icon(Icons.logout), label: const Text('Выйти из аккаунта')),
  ]);
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.icon, required this.title, required this.subtitle});
  final IconData icon; final String title; final String subtitle;
  @override
  Widget build(BuildContext context) => Center(child: Padding(padding: const EdgeInsets.all(28), child: Column(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 52, color: Colors.grey.shade400), const SizedBox(height: 14), Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)), const SizedBox(height: 6), Text(subtitle, textAlign: TextAlign.center, style: TextStyle(color: Colors.grey.shade600))])));
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.onRetry}); final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => Center(child: Column(mainAxisSize: MainAxisSize.min, children: [const Text('Не удалось загрузить данные'), const SizedBox(height: 10), OutlinedButton(onPressed: onRetry, child: const Text('Повторить'))]));
}
