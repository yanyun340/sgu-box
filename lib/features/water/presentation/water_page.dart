import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/services/launch_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tactile_card.dart';
import '../domain/water_models.dart';
import 'water_controller.dart';

class WaterPage extends ConsumerStatefulWidget {
  const WaterPage({super.key});

  @override
  ConsumerState<WaterPage> createState() => _WaterPageState();
}

class _WaterPageState extends ConsumerState<WaterPage>
    with WidgetsBindingObserver {
  final _phoneCtrl = TextEditingController();
  final _captchaCtrl = TextEditingController();
  final _smsCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _bindCtrl = TextEditingController();

  bool _quzhiUsePassword = false;
  bool _obscurePassword = true;
  bool _showManualQuzhiBind = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final notifier = ref.read(waterProvider.notifier);
      await notifier.ensureInitialized();
      if (!mounted) return;
      var st = ref.read(waterProvider);
      // 若另一家服务商正在用水中，优先自动聚焦正在用水的界面，防止从工具箱直达时找不到停水按钮
      final activeVendor = st.activeVendor;
      if (activeVendor != null && activeVendor != st.selectedVendor) {
        notifier.selectVendor(activeVendor);
        st = ref.read(waterProvider);
      }
      if (st.current.phone.isNotEmpty && _phoneCtrl.text.isEmpty) {
        _phoneCtrl.text = st.current.phone;
      }
      if (st.current.loggedIn) {
        notifier.refreshVendor(st.selectedVendor, silent: true);
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _phoneCtrl.dispose();
    _captchaCtrl.dispose();
    _smsCtrl.dispose();
    _passwordCtrl.dispose();
    _bindCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final st = ref.read(waterProvider);
      if (st.current.loggedIn) {
        ref
            .read(waterProvider.notifier)
            .refreshVendor(st.selectedVendor, silent: true);
      }
    }
  }

  void _syncPhoneFieldForVendor(VendorWaterState next) {
    if (next.phone.isNotEmpty) {
      _phoneCtrl.text = next.phone;
    }
    _captchaCtrl.clear();
    _smsCtrl.clear();
    _passwordCtrl.clear();
  }

  Future<void> _confirmLogout(WaterVendor vendor) async {
    final current = ref.read(waterProvider).stateFor(vendor);
    if (current.isInUse || current.isBusy) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请等待操作完成并确认停止用水后再退出')),
      );
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('退出${vendor.displayName}'),
        content: const Text('仅清除本机保存的该水控账号登录态，不会影响其他服务。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('退出'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      await ref.read(waterProvider.notifier).logout(vendor);
    }
  }

  Widget _buildVendorPickerOnboarding(
    BuildContext context,
    ValueChanged<WaterVendor> onPick,
  ) {
    final p = context.palette;
    final isDark = context.isDark;

    Widget buildVendorCard({
      required WaterVendor vendor,
      required IconData icon,
      required String subtitle,
      required Color bg,
      required Color fg,
    }) {
      return TactileCard(
        onTap: () {
          HapticFeedback.selectionClick();
          onPick(vendor);
        },
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(icon, color: fg, size: 24),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    vendor.displayName,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: p.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              color: p.textTertiary,
            ),
          ],
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      children: [
        Text(
          '选择你所在宿舍的热水服务商',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: p.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '选定后下次点击「宿舍热水」将直接进入对应界面；后续可随时在首页长按卡片或右上角菜单切换。',
          style: TextStyle(
            fontSize: 13,
            height: 1.45,
            color: p.textSecondary,
          ),
        ),
        const SizedBox(height: 18),
        buildVendorCard(
          vendor: WaterVendor.tanei,
          icon: Icons.water_drop_outlined,
          subtitle: '纯云端控水，登录后可一键开停水与查看供水时段',
          bg: isDark ? const Color(0xFF123434) : AppColors.accentSoft,
          fg: isDark ? const Color(0xFF5EEAD4) : AppColors.accent,
        ),
        const SizedBox(height: 12),
        buildVendorCard(
          vendor: WaterVendor.quzhi,
          icon: Icons.shower_outlined,
          subtitle: '支持云端水表一键控水，蓝牙水表可直达支付宝免广告小程序',
          bg: p.primarySoft,
          fg: p.primary,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final water = ref.watch(waterProvider);
    final notifier = ref.read(waterProvider.notifier);
    final isLoading = !water.initialized && !water.hasChosenVendor;
    final showOnboarding =
        water.initialized && !water.hasChosenVendor && !water.isAnyWaterActive;
    final vendor = water.selectedVendor;
    final otherVendor = vendor == WaterVendor.tanei
        ? WaterVendor.quzhi
        : WaterVendor.tanei;
    final vState = water.stateFor(vendor);
    final otherActive = water.stateFor(otherVendor).isInUse;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          (isLoading || showOnboarding) ? '宿舍热水' : vendor.displayName,
        ),
        actions: [
          if (!isLoading && !showOnboarding && vState.loggedIn)
            IconButton(
              tooltip: '刷新状态',
              onPressed: vState.isRefreshing
                  ? null
                  : () {
                      HapticFeedback.selectionClick();
                      notifier.refreshVendor(vendor);
                    },
              icon: vState.isRefreshing
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: p.primary,
                      ),
                    )
                  : const Icon(CupertinoIcons.refresh),
            ),
          if (!isLoading && !showOnboarding)
            PopupMenuButton<String>(
              tooltip: '更多选项',
              onSelected: (val) {
                if (val == 'switch_vendor') {
                  HapticFeedback.selectionClick();
                  notifier.setPreferredVendor(otherVendor);
                  _syncPhoneFieldForVendor(water.stateFor(otherVendor));
                } else if (val == 'logout') {
                  _confirmLogout(vendor);
                }
              },
              itemBuilder: (ctx) => [
                PopupMenuItem(
                  value: 'switch_vendor',
                  child: Text(
                    otherActive
                        ? '切换到${otherVendor.displayName}（正在用水）'
                        : '切换到${otherVendor.displayName}',
                  ),
                ),
                if (vState.loggedIn)
                  const PopupMenuItem(
                    value: 'logout',
                    child: Text('退出当前账号'),
                  ),
              ],
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: isLoading
            ? const Center(child: CircularProgressIndicator())
            : showOnboarding
                ? _buildVendorPickerOnboarding(
                    context,
                    (chosen) {
                      notifier.setPreferredVendor(chosen);
                      _syncPhoneFieldForVendor(water.stateFor(chosen));
                    },
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                    children: [
                      // 简洁服务商说明
                      Text(
                        vendor.shortDesc,
                        style: TextStyle(fontSize: 12.5, color: p.textSecondary),
                      ),
                      const SizedBox(height: 12),

                      // 状态反馈提示条
                      if (vState.message != null &&
                          vState.message!.isNotEmpty) ...[
                        _StatusBanner(
                          message: vState.message!,
                          isError: vState.isError,
                        ),
                        const SizedBox(height: 12),
                      ],

                      // 主内容区：未登录 -> 登录卡；已登录 -> 一键控水主卡
                      if (!vState.loggedIn)
                        _buildLoginCard(context, vendor, vState, notifier)
                      else ...[
                        _buildControlHeroCard(context, vendor, vState, notifier),
                        if (vendor == WaterVendor.quzhi) ...[
                          const SizedBox(height: 12),
                          _buildQuzhiBindCard(context, vState, notifier),
                        ],
                      ],

                      const SizedBox(height: 14),
                      _buildFallbackCard(context, vendor),
                    ],
                  ),
      ),
    );
  }

  Widget _buildLoginCard(
    BuildContext context,
    WaterVendor vendor,
    VendorWaterState vState,
    WaterController notifier,
  ) {
    final p = context.palette;
    final isTanei = vendor == WaterVendor.tanei;

    return TactileCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '登录${vendor.displayName}',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: p.textPrimary,
                ),
              ),
              const Spacer(),
              if (!isTanei)
                TextButton(
                  onPressed: () {
                    setState(() => _quzhiUsePassword = !_quzhiUsePassword);
                  },
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    _quzhiUsePassword ? '改用短信登录' : '改用密码登录',
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            isTanei
                ? '登录一次自动同步已绑定的宿舍水表，支持 365 天免重登'
                : '登录趣智校园账号后可查看余额并控制已绑定的云端水表',
            style: TextStyle(fontSize: 12.5, color: p.textSecondary),
          ),
          const SizedBox(height: 16),

          // 手机号输入
          TextField(
            controller: _phoneCtrl,
            keyboardType: TextInputType.phone,
            maxLength: 11,
            decoration: const InputDecoration(
              labelText: '手机号',
              hintText: '输入绑定的 11 位手机号',
              counterText: '',
              prefixIcon: Icon(CupertinoIcons.phone, size: 18),
            ),
          ),
          const SizedBox(height: 12),

          // 塔内生活：图形验证码行
          if (isTanei) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: TextField(
                    controller: _captchaCtrl,
                    decoration: const InputDecoration(
                      labelText: '图形验证码',
                      hintText: '点击右侧获取',
                      prefixIcon: Icon(CupertinoIcons.shield, size: 18),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                GestureDetector(
                  onTap: vState.isBusy
                      ? null
                      : () => notifier.loadCaptcha(vendor, _phoneCtrl.text),
                  child: Container(
                    width: 136,
                    height: 48,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 4,
                    ),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: vState.captcha != null
                          ? Colors.white
                          : p.surfaceMuted,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: p.border, width: 0.5),
                    ),
                    child: vState.captcha != null
                        ? Image.memory(
                            vState.captcha!.imageBytes,
                            fit: BoxFit.contain,
                            filterQuality: FilterQuality.medium,
                          )
                        : Text(
                            '获取图形码',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: p.primary,
                            ),
                          ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
          ],

          // 密码登录或短信验证码登录
          if (!isTanei && _quzhiUsePassword) ...[
            TextField(
              controller: _passwordCtrl,
              obscureText: _obscurePassword,
              decoration: InputDecoration(
                labelText: '登录密码',
                hintText: '输入趣智校园密码',
                prefixIcon: const Icon(CupertinoIcons.lock, size: 18),
                suffixIcon: IconButton(
                  onPressed: () =>
                      setState(() => _obscurePassword = !_obscurePassword),
                  icon: Icon(
                    _obscurePassword
                        ? CupertinoIcons.eye
                        : CupertinoIcons.eye_slash,
                    size: 18,
                  ),
                ),
              ),
            ),
          ] else ...[
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _smsCtrl,
                    keyboardType: TextInputType.number,
                    maxLength: 8,
                    decoration: const InputDecoration(
                      labelText: '短信验证码',
                      hintText: '输入收到的验证码',
                      counterText: '',
                      prefixIcon: Icon(CupertinoIcons.mail, size: 18),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  height: 48,
                  child: OutlinedButton(
                    onPressed: (vState.isBusy || vState.smsCooldownSec > 0)
                        ? null
                        : () => notifier.sendSmsCode(
                              vendor,
                              phone: _phoneCtrl.text,
                              captchaCode: _captchaCtrl.text,
                            ),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(
                      vState.smsCooldownSec > 0
                          ? '${vState.smsCooldownSec}s'
                          : '获取短信',
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                ),
              ],
            ),
          ],

          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: FilledButton(
              onPressed: vState.isBusy
                  ? null
                  : () {
                      FocusScope.of(context).unfocus();
                      HapticFeedback.lightImpact();
                      if (!isTanei && _quzhiUsePassword) {
                        notifier.loginWithPassword(
                          vendor,
                          phone: _phoneCtrl.text,
                          password: _passwordCtrl.text,
                        );
                      } else {
                        notifier.loginWithSms(
                          vendor,
                          phone: _phoneCtrl.text,
                          smsCode: _smsCtrl.text,
                        );
                      }
                    },
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: vState.isBusy
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Text(
                      '登录并同步水表',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            '凭据仅通过系统安全存储加密保存在本机，不会上传至任何第三方服务器。',
            style: TextStyle(fontSize: 11.5, color: p.textTertiary),
          ),
        ],
      ),
    );
  }

  Widget _buildControlHeroCard(
    BuildContext context,
    WaterVendor vendor,
    VendorWaterState vState,
    WaterController notifier,
  ) {
    final p = context.palette;
    final isDark = context.isDark;
    final device = vState.device;
    final order = vState.activeOrder;
    final isInUse = vState.isInUse;
    final blockedReason = vState.startBlockedReason;

    final accentColor = isDark ? const Color(0xFF2DD4BF) : AppColors.accent;
    final onlineColor = isInUse
        ? AppColors.danger
        : (device?.isOnline == true ? const Color(0xFF10B981) : p.textTertiary);

    return TactileCard(
      padding: const EdgeInsets.all(20),
      borderColor: isInUse ? AppColors.danger.withValues(alpha: 0.45) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 顶部房号与在线状态
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: onlineColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          isInUse
                              ? '水表已开启 · 持续计费中'
                              : (device?.statusDesc ?? '已登录'),
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: isInUse ? AppColors.danger : p.textSecondary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      device != null && device.imeiOrSn.isNotEmpty
                          ? device.shortLabel
                          : '尚未绑定水表',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.5,
                        color: p.textPrimary,
                      ),
                    ),
                    if (device != null && device.schoolName.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        device.schoolName,
                        style: TextStyle(
                          fontSize: 12,
                          color: p.textTertiary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (device?.balance != null)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: p.surfaceMuted.withValues(alpha: isDark ? 0.6 : 0.7),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        vendor == WaterVendor.tanei ? '个人余额' : '账户余额',
                        style: TextStyle(
                          fontSize: 11,
                          color: p.textTertiary,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        '¥${device!.balance!.toStringAsFixed(2)}',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: device.isBalanceInsufficient
                              ? AppColors.danger
                              : p.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),

          // 塔内生活：宿舍公共账户余额展示（共用模式直接在热水表滑动开启）
          if (vendor == WaterVendor.tanei &&
              device != null &&
              device.publicBalance != null) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: p.surfaceMuted.withValues(alpha: isDark ? 0.4 : 0.55),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(
                    CupertinoIcons.group,
                    size: 15,
                    color: p.textSecondary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '宿舍公共余额 ¥${device.publicBalance!.toStringAsFixed(2)}'
                      '${(device.publicGivenBalance ?? 0) > 0 ? '（含补贴 ¥${device.publicGivenBalance!.toStringAsFixed(2)}）' : ''}'
                      ' · 共用模式在水表直接滑动开启',
                      style: TextStyle(
                        fontSize: 12,
                        color: p.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],

          // 供水时段与自动关阀信息
          if (device != null &&
              (device.supplyTimes.isNotEmpty ||
                  device.autoOffSeconds != null)) ...[
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (device.supplyTimes.isNotEmpty)
                  _InfoPill(
                    icon: CupertinoIcons.clock,
                    label: device.isSupplyOpen
                        ? '供水中 · ${device.supplyTimes.join(' / ')}'
                        : '非供水时段 · ${device.supplyTimes.join(' / ')}',
                    highlight: device.isSupplyOpen,
                  ),
                if (device.autoOffSeconds != null)
                  _InfoPill(
                    icon: CupertinoIcons.timer,
                    label: '${device.autoOffSeconds! ~/ 60} 分钟不出水自动关阀',
                  ),
              ],
            ),
          ],

          const SizedBox(height: 20),

          // 用水中计时卡片
          if (isInUse && order != null) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: AppColors.danger.withValues(alpha: isDark ? 0.16 : 0.08),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.water_drop_rounded,
                    color: AppColors.danger,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _OrderElapsedText(order: order),
                        const SizedBox(height: 2),
                        Text(
                          '订单号 ${order.orderNo} · 每 4 秒自动同步状态',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: p.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],

          // 核心大号一键触感按钮
          _WaterActionButton(
            label: isInUse
                ? '停止用水'
                : (vState.startCooldownSec > 0
                    ? '请确认出水状态 (${vState.startCooldownSec}s)'
                    : '一键开始用水'),
            icon: isInUse ? Icons.stop_rounded : Icons.power_settings_new_rounded,
            color: isInUse ? AppColors.danger : accentColor,
            busy: vState.isBusy,
            enabled: isInUse ? !vState.isBusy : vState.canStartWater,
            onTap: () {
              HapticFeedback.mediumImpact();
              if (isInUse) {
                notifier.stopWater(vendor);
              } else {
                notifier.startWater(vendor);
              }
            },
          ),

          // 无法启动时的清晰引导文案
          if (!isInUse && blockedReason != null) ...[
            const SizedBox(height: 10),
            Text(
              blockedReason,
              style: TextStyle(
                fontSize: 12.5,
                color: p.textSecondary,
              ),
            ),
          ] else if (!isInUse && device != null && !device.isSupplyOpen) ...[
            const SizedBox(height: 10),
            Text(
              '当前非供水时段，仍可开水（管路剩余热水可能不多）',
              style: TextStyle(
                fontSize: 12.5,
                color: p.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _openQuzhiScanner(WaterController notifier) async {
    FocusScope.of(context).unfocus();
    final scannedMac = await context.push<String>('/quzhi-scan');
    if (!mounted || scannedMac == null || scannedMac.isEmpty) return;
    final ok = await notifier.bindDevice(WaterVendor.quzhi, scannedMac);
    if (ok && mounted) {
      _bindCtrl.clear();
      setState(() => _showManualQuzhiBind = false);
    }
  }

  Widget _buildQuzhiBindCard(
    BuildContext context,
    VendorWaterState vState,
    WaterController notifier,
  ) {
    final p = context.palette;
    final hasBound = vState.device != null && vState.device!.imeiOrSn.isNotEmpty;
    return TactileCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            hasBound ? '更换趣智水表' : '绑定趣智水表',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: p.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '直接扫水表贴纸上的二维码自动识别 MAC（不要输外壳短编号如 QEd9463），也支持从相册选二维码照片',
            style: TextStyle(
              fontSize: 12,
              height: 1.45,
              color: p.textSecondary,
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: FilledButton.icon(
              onPressed: vState.isBusy
                  ? null
                  : () => _openQuzhiScanner(notifier),
              icon: const Icon(Icons.qr_code_scanner_rounded, size: 19),
              label: const Text('扫水表二维码 / 相册选图'),
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Center(
            child: TextButton.icon(
              onPressed: () => setState(
                () => _showManualQuzhiBind = !_showManualQuzhiBind,
              ),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: Icon(
                _showManualQuzhiBind
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.keyboard_arrow_down_rounded,
                size: 17,
              ),
              label: const Text(
                '手动输入 12 位 MAC 地址',
                style: TextStyle(fontSize: 12.5),
              ),
            ),
          ),
          if (_showManualQuzhiBind) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _bindCtrl,
                    decoration: const InputDecoration(
                      hintText: '如 AA:BB:CC:DD:EE:FF 或粘贴二维码内容',
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton.tonal(
                  onPressed: vState.isBusy
                      ? null
                      : () async {
                          FocusScope.of(context).unfocus();
                          final ok = await notifier.bindDevice(
                            WaterVendor.quzhi,
                            _bindCtrl.text,
                          );
                          if (ok && mounted) {
                            _bindCtrl.clear();
                            setState(() => _showManualQuzhiBind = false);
                          }
                        },
                  child: const Text('绑定'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFallbackCard(BuildContext context, WaterVendor vendor) {
    final p = context.palette;
    final isTanei = vendor == WaterVendor.tanei;
    return TactileCard(
      onTap: () {
        if (isTanei) {
          LaunchService.openWeChatMiniProgramBySearch(
            context,
            miniProgramName: '塔内生活',
          );
        } else {
          LaunchService.openQuzhiAlipay(context);
        }
      },
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          Icon(
            Icons.account_balance_wallet_outlined,
            size: 20,
            color: p.primary,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isTanei ? '余额充值 / 换绑宿舍（打开塔内生活）' : '余额充值 / 官方小程序（跳转趣智校园）',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  isTanei
                      ? '自动复制「塔内生活」并打开微信，搜索进入充值与换绑宿舍'
                      : '云端水表可直接在本页控水；一键直达支付宝「趣智校园」官方小程序充值，蓝牙款也可在小程序开阀',
                  style: TextStyle(fontSize: 11.5, color: p.textTertiary),
                ),
              ],
            ),
          ),
          Icon(
            CupertinoIcons.chevron_forward,
            size: 15,
            color: p.textTertiary,
          ),
        ],
      ),
    );
  }
}

/// 只在显示当前订单时刷新计时文字，订单轮询由控制器独立负责。
class _OrderElapsedText extends ConsumerStatefulWidget {
  const _OrderElapsedText({required this.order});

  final WaterActiveOrder order;

  @override
  ConsumerState<_OrderElapsedText> createState() => _OrderElapsedTextState();
}

class _OrderElapsedTextState extends ConsumerState<_OrderElapsedText>
    with WidgetsBindingObserver {
  Timer? _timer;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = TickerMode.valuesOf(context).enabled;
    _syncTimer(WidgetsBinding.instance.lifecycleState);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _syncTimer(state);
    if (_visible && state == AppLifecycleState.resumed) setState(() {});
  }

  void _syncTimer(AppLifecycleState? state) {
    if (_visible && (state == null || state == AppLifecycleState.resumed)) {
      _timer ??= Timer.periodic(const Duration(seconds: 1), (_) {
        setState(() {});
      });
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final elapsed = ref.read(waterProvider.notifier).elapsedFor(widget.order);
    final minutes = elapsed.inMinutes.toString().padLeft(2, '0');
    final seconds = (elapsed.inSeconds % 60).toString().padLeft(2, '0');
    return Text(
      '本次已开启 $minutes:$seconds',
      style: TextStyle(
        fontSize: 14.5,
        fontWeight: FontWeight.w700,
        color: context.palette.textPrimary,
      ),
    );
  }
}

class _WaterActionButton extends StatefulWidget {
  const _WaterActionButton({
    required this.label,
    required this.icon,
    required this.color,
    required this.busy,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Color color;
  final bool busy;
  final bool enabled;
  final VoidCallback onTap;

  @override
  State<_WaterActionButton> createState() => _WaterActionButtonState();
}

class _WaterActionButtonState extends State<_WaterActionButton> {
  static const Curve _easeOut = Cubic(0.23, 1.0, 0.32, 1.0);
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final active = widget.enabled && !widget.busy;

    return GestureDetector(
      onTapDown: active ? (_) => setState(() => _pressed = true) : null,
      onTapUp: active ? (_) => setState(() => _pressed = false) : null,
      onTapCancel: active ? () => setState(() => _pressed = false) : null,
      onTap: active ? widget.onTap : null,
      child: AnimatedScale(
        scale: (_pressed && !reduceMotion) ? 0.97 : 1.0,
        duration: Duration(milliseconds: _pressed ? 100 : 170),
        curve: _easeOut,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: _easeOut,
          width: double.infinity,
          height: 54,
          decoration: BoxDecoration(
            color: active ? widget.color : p.surfaceMuted,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Center(
            child: widget.busy
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: Colors.white,
                    ),
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        widget.icon,
                        size: 20,
                        color: active ? Colors.white : p.textTertiary,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        widget.label,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: active ? Colors.white : p.textTertiary,
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

class _StatusBanner extends StatelessWidget {
  const _StatusBanner({required this.message, required this.isError});

  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    final fg = isError
        ? AppColors.danger
        : (isDark ? const Color(0xFF5EEAD4) : AppColors.accent);
    final bg = fg.withValues(alpha: isDark ? 0.16 : 0.10);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(
            isError
                ? CupertinoIcons.exclamationmark_circle
                : CupertinoIcons.checkmark_circle,
            size: 16,
            color: fg,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoPill extends StatelessWidget {
  const _InfoPill({
    required this.icon,
    required this.label,
    this.highlight = false,
  });

  final IconData icon;
  final String label;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = context.isDark;
    final fg = highlight
        ? (isDark ? const Color(0xFF5EEAD4) : AppColors.accent)
        : p.textSecondary;
    final bg = highlight
        ? (isDark ? const Color(0xFF123434) : AppColors.accentSoft)
        : p.surfaceMuted.withValues(alpha: isDark ? 0.55 : 0.7);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12.5, color: fg),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
