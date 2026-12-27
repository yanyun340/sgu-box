import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/services/launch_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../../core/widgets/ios_segmented_control.dart';
import '../../../core/widgets/liquid_glass.dart';
import '../../../core/widgets/tactile_card.dart';
import '../../timetable/domain/course_model.dart';
import '../../timetable/presentation/timetable_controller.dart';
import '../data/sgu_campus_guide_data.dart';

/// 韶关学院离线速查卡片（宿舍报修、常用电话、官方作息校历、楼宇分布）
class CampusGuidePage extends ConsumerStatefulWidget {
  const CampusGuidePage({super.key});

  @override
  ConsumerState<CampusGuidePage> createState() => _CampusGuidePageState();
}

class _CampusGuidePageState extends ConsumerState<CampusGuidePage> {
  int _tabIndex = 0;
  List<CampusContact> _customContacts = const [];

  @override
  void initState() {
    super.initState();
    _loadCustomContacts();
  }

  Future<void> _loadCustomContacts() async {
    final list = await SguCampusGuideData.loadCustomContacts();
    if (mounted) {
      setState(() => _customContacts = list);
    }
  }

  Future<void> _dialPhone(String phone) async {
    final sanitized = phone.replaceAll(RegExp(r'[^0-9+\-]'), '');
    if (sanitized.isEmpty) return;
    final uri = Uri(scheme: 'tel', path: sanitized);
    bool ok = false;
    try {
      ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      ok = false;
    }
    if (!ok && mounted) {
      await Clipboard.setData(ClipboardData(text: sanitized));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已复制号码 $sanitized，请到拨号盘粘贴拨打')),
      );
    }
  }

  Future<void> _openRepairWeChat() async {
    await LaunchService.openWeChatMiniProgram(
      context,
      appId: 'wx1dd5a099f28e120d',
      miniProgramName: SguCampusGuideData.repairMiniProgramName,
      path: 'pages/index/index',
    );
  }

  Future<void> _openWeWork() async {
    await LaunchService.openAppByPackages(
      context,
      packages: const ['com.tencent.wework'],
      appName: '企业微信',
      fallbackScheme: 'wxwork://',
    );
  }

  Future<void> _showAddCustomContactDialog() async {
    final created = await showAppModalBottomSheet<CampusContact>(
      context: context,
      builder: (_) => const _AddCustomContactSheet(),
    );
    if (created == null) return;
    final next = [..._customContacts, created];
    await SguCampusGuideData.saveCustomContacts(next);
    if (mounted) {
      setState(() => _customContacts = next);
    }
  }

  Future<void> _deleteCustomContact(int index) async {
    final next = List<CampusContact>.from(_customContacts)..removeAt(index);
    await SguCampusGuideData.saveCustomContacts(next);
    if (mounted) {
      setState(() => _customContacts = next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final timetable = ref.watch(timetableProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('韶院离线速查'),
        actions: [
          if (_tabIndex == 0)
            IconButton(
              tooltip: '添加常用电话',
              onPressed: _showAddCustomContactDialog,
              icon: const Icon(Icons.add_call, size: 22),
            ),
          if (_tabIndex == 2)
            TextButton.icon(
              onPressed: () => context.push('/campus-map'),
              icon: const Icon(Icons.map_outlined, size: 18),
              label: const Text('地图'),
            ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
            child: IosSlidingSegmentedControl(
              labels: const ['报修与电话', '作息与校历', '楼宇与苑区'],
              selectedIndex: _tabIndex,
              height: 42,
              onSelected: (index) => setState(() => _tabIndex = index),
            ),
          ),
          Expanded(
            child: switch (_tabIndex) {
              0 => _buildContactsTab(context),
              1 => _buildCalendarTab(context, timetable),
              _ => _buildBuildingsTab(context),
            },
          ),
        ],
      ),
    );
  }

  Widget _buildContactsTab(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      children: [
        // 宿舍线上报修直达卡
        TactileCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF123434)
                          : AppColors.accentSoft,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(
                      Icons.build_circle_outlined,
                      color: isDark ? const Color(0xFF5EEAD4) : AppColors.accent,
                      size: 21,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '宿舍线上报修直达',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: p.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '微信小程序「Dixiu」一键报修（另可通过企业微信/智慧后勤）',
                          style: TextStyle(
                            fontSize: 12,
                            color: p.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _openRepairWeChat,
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                      ),
                      icon: const Icon(Icons.wechat_rounded, size: 18),
                      label: const Text(
                        '直达 Dixiu 报修小程序',
                        style: TextStyle(fontSize: 13),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: _openWeWork,
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                    ),
                    child: const Text('企业微信', style: TextStyle(fontSize: 13)),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        if (_customContacts.isNotEmpty) ...[
          const _SectionLabel(title: '我的常用电话（宿管 / 辅导员）'),
          const SizedBox(height: 6),
          TactileCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                for (var i = 0; i < _customContacts.length; i++) ...[
                  if (i > 0) Divider(height: 1, indent: 16, color: p.border),
                  _ContactRow(
                    contact: _customContacts[i],
                    onDial: () => _dialPhone(_customContacts[i].phone),
                    onDelete: () => _deleteCustomContact(i),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],

        const _SectionLabel(title: '宿舍报修与后勤值班'),
        const SizedBox(height: 6),
        TactileCard(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              for (var i = 0;
                  i < SguCampusGuideData.repairContacts.length;
                  i++) ...[
                if (i > 0) Divider(height: 1, indent: 16, color: p.border),
                _ContactRow(
                  contact: SguCampusGuideData.repairContacts[i],
                  onDial: () =>
                      _dialPhone(SguCampusGuideData.repairContacts[i].phone),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),

        const _SectionLabel(title: '教务处与综合咨询'),
        const SizedBox(height: 6),
        TactileCard(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              for (var i = 0;
                  i < SguCampusGuideData.academicContacts.length;
                  i++) ...[
                if (i > 0) Divider(height: 1, indent: 16, color: p.border),
                _ContactRow(
                  contact: SguCampusGuideData.academicContacts[i],
                  onDial: () =>
                      _dialPhone(SguCampusGuideData.academicContacts[i].phone),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),

        const _SectionLabel(title: '紧急求助'),
        const SizedBox(height: 6),
        TactileCard(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              for (var i = 0;
                  i < SguCampusGuideData.emergencyContacts.length;
                  i++) ...[
                if (i > 0) Divider(height: 1, indent: 16, color: p.border),
                _ContactRow(
                  contact: SguCampusGuideData.emergencyContacts[i],
                  onDial: () =>
                      _dialPhone(SguCampusGuideData.emergencyContacts[i].phone),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCalendarTab(BuildContext context, TimetableState timetable) {
    final p = context.palette;
    final startStr = DateFormat('yyyy-MM-dd').format(timetable.semesterStart);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      children: [
        TactileCard(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '当前第 ${timetable.currentWeek} 教学周',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: p.primary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '学期第一周周一：$startStr（可在工具箱调整）',
                      style: TextStyle(fontSize: 12.5, color: p.textSecondary),
                    ),
                  ],
                ),
              ),
              Icon(Icons.calendar_month_rounded, size: 30, color: p.primary),
            ],
          ),
        ),
        const SizedBox(height: 14),
        const _SectionLabel(title: '韶关学院官方 1–12 节作息时间表'),
        const SizedBox(height: 6),
        TactileCard(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            children: [
              for (var i = 0;
                  i < SguCampusGuideData.timetableSectionCount &&
                      i < SectionTime.defaults.length;
                  i++) ...[
                if (i > 0) Divider(height: 1, indent: 16, color: p.border),
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  child: Row(
                    children: [
                      Container(
                        width: 68,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: i < 10 ? p.primarySoft : p.surfaceMuted,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '第 ${SectionTime.defaults[i].section} 节',
                          maxLines: 1,
                          softWrap: false,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: i < 10 ? p.primary : p.textSecondary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        SguCampusGuideData.sectionPeriodLabel(
                          SectionTime.defaults[i].section,
                        ),
                        style: TextStyle(
                          fontSize: 13,
                          color: p.textTertiary,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${SectionTime.defaults[i].start} - ${SectionTime.defaults[i].end}',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: p.textPrimary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBuildingsTab(BuildContext context) {
    final p = context.palette;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      children: [
        TactileCard(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Icon(Icons.location_city_rounded, size: 22, color: p.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  SguCampusGuideData.campusAddress,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: p.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        ...SguCampusGuideData.buildings.map(
          (b) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: TactileCard(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          b.name,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: p.textPrimary,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: p.primarySoft,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          b.area,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: p.primary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    b.desc,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.45,
                      color: p.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.title});
  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: context.palette.textSecondary,
        ),
      ),
    );
  }
}

class _ContactRow extends StatelessWidget {
  const _ContactRow({
    required this.contact,
    required this.onDial,
    this.onDelete,
  });

  final CampusContact contact;
  final VoidCallback onDial;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      title: Text(
        contact.name,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: p.textPrimary,
        ),
      ),
      subtitle: Text(
        contact.note.isEmpty ? contact.phone : '${contact.phone} · ${contact.note}',
        style: TextStyle(
          fontSize: 12,
          color: p.textSecondary,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onDelete != null)
            IconButton(
              icon: Icon(Icons.delete_outline, size: 19, color: p.textTertiary),
              onPressed: onDelete,
            ),
          TactilePress(
            onTap: onDial,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: p.primarySoft,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.call_rounded, size: 14, color: p.primary),
                  const SizedBox(width: 4),
                  Text(
                    '拨打',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: p.primary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AddCustomContactSheet extends StatefulWidget {
  const _AddCustomContactSheet();

  @override
  State<_AddCustomContactSheet> createState() => _AddCustomContactSheetState();
}

class _AddCustomContactSheetState extends State<_AddCustomContactSheet> {
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _phoneCtrl = TextEditingController();
  final TextEditingController _noteCtrl = TextEditingController();

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _nameCtrl.text.trim();
    final phone = _phoneCtrl.text.trim();
    if (name.isEmpty || phone.isEmpty) {
      Navigator.pop(context);
      return;
    }
    Navigator.pop(
      context,
      CampusContact(
        name: name,
        phone: phone,
        category: '我的收藏',
        note: _noteCtrl.text.trim(),
        isCustom: true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return AppBottomSheetScaffold(
      header: Text(
        '添加我的常用电话',
        style: TextStyle(
          fontSize: 17.5,
          fontWeight: FontWeight.w700,
          color: p.textPrimary,
        ),
      ),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _nameCtrl,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: '名称（如：丁香苑宿管 / 辅导员）',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _phoneCtrl,
            keyboardType: TextInputType.phone,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: '电话号码',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _noteCtrl,
            decoration: const InputDecoration(
              labelText: '备注（可选）',
            ),
          ),
        ],
      ),
      footer: Row(
        children: [
          Expanded(
            child: OutlinedButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FilledButton(
              onPressed: _submit,
              child: const Text('保存'),
            ),
          ),
        ],
      ),
    );
  }
}
