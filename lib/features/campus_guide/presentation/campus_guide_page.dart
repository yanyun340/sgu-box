import 'dart:ui' show FontFeature;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/services/launch_service.dart';
import '../../../core/theme/app_theme.dart';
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
    await Clipboard.setData(
      const ClipboardData(text: SguCampusGuideData.repairMiniProgramName),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('已复制小程序名「Dixiu」，请在微信顶部搜索进入在线报修'),
          duration: Duration(seconds: 3),
        ),
      );
    await LaunchService.openAppByPackages(
      context,
      packages: const ['com.tencent.mm'],
      appName: '微信',
      fallbackScheme: 'weixin://',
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
    final nameCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final noteCtrl = TextEditingController();

    try {
      final saved = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('添加我的常用电话'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(
                  labelText: '名称（如：丁香苑宿管 / 辅导员）',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: phoneCtrl,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: '电话号码',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: noteCtrl,
                decoration: const InputDecoration(
                  labelText: '备注（可选）',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('保存'),
            ),
          ],
        ),
      );

      if (saved == true) {
        final name = nameCtrl.text.trim();
        final phone = phoneCtrl.text.trim();
        if (name.isNotEmpty && phone.isNotEmpty) {
          final next = [
            ..._customContacts,
            CampusContact(
              name: name,
              phone: phone,
              category: '我的收藏',
              note: noteCtrl.text.trim(),
              isCustom: true,
            ),
          ];
          await SguCampusGuideData.saveCustomContacts(next);
          if (mounted) {
            setState(() => _customContacts = next);
          }
        }
      }
    } finally {
      nameCtrl.dispose();
      phoneCtrl.dispose();
      noteCtrl.dispose();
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
    final p = context.palette;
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
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: p.surfaceMuted,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  _TabPill(
                    label: '报修与电话',
                    selected: _tabIndex == 0,
                    onTap: () => setState(() => _tabIndex = 0),
                  ),
                  _TabPill(
                    label: '作息与校历',
                    selected: _tabIndex == 1,
                    onTap: () => setState(() => _tabIndex = 1),
                  ),
                  _TabPill(
                    label: '楼宇与苑区',
                    selected: _tabIndex == 2,
                    onTap: () => setState(() => _tabIndex = 2),
                  ),
                ],
              ),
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
                        '复制 Dixiu 去微信报修',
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
          _SectionLabel(title: '我的常用电话（宿管 / 辅导员）'),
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

        _SectionLabel(title: '宿舍报修与后勤值班'),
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

        _SectionLabel(title: '教务处与综合咨询'),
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

        _SectionLabel(title: '紧急求助'),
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
        _SectionLabel(title: '韶关学院官方 1–10 节作息时间表'),
        const SizedBox(height: 6),
        TactileCard(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            children: [
              for (var i = 0; i < 10; i++) ...[
                if (i > 0) Divider(height: 1, indent: 16, color: p.border),
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  child: Row(
                    children: [
                      Container(
                        width: 58,
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        decoration: BoxDecoration(
                          color: p.primarySoft,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '第 ${SectionTime.defaults[i].section} 节',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: p.primary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        i < 4 ? '上午' : (i < 8 ? '下午' : '晚上'),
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

class _TabPill extends StatelessWidget {
  const _TabPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: selected ? p.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? p.textPrimary : p.textSecondary,
            ),
          ),
        ),
      ),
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
          FilledButton.tonal(
            onPressed: onDial,
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.call_rounded, size: 14),
                SizedBox(width: 4),
                Text('拨打', style: TextStyle(fontSize: 12.5)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
