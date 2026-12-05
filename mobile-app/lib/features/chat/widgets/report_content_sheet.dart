import 'package:flutter/material.dart';
import '../../../core/constants/app_theme.dart';
import '../services/moderation_service.dart';

class ReportContentSheet extends StatefulWidget {
  final String targetType; // MESSAGE | USER | REVIEW | CONVERSATION
  final String targetId;
  final String? targetUserId;
  final String? conversationId;
  final String title;
  final String? subtitle;

  const ReportContentSheet({
    super.key,
    required this.targetType,
    required this.targetId,
    this.targetUserId,
    this.conversationId,
    required this.title,
    this.subtitle,
  });

  static Future<bool?> show(
    BuildContext context, {
    required String targetType,
    required String targetId,
    String? targetUserId,
    String? conversationId,
    required String title,
    String? subtitle,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ReportContentSheet(
        targetType: targetType,
        targetId: targetId,
        targetUserId: targetUserId,
        conversationId: conversationId,
        title: title,
        subtitle: subtitle,
      ),
    );
  }

  @override
  State<ReportContentSheet> createState() => _ReportContentSheetState();
}

class _ReportContentSheetState extends State<ReportContentSheet> {
  String _selectedReason = 'HARASSMENT';
  final TextEditingController _noteCtrl = TextEditingController();
  bool _isSubmitting = false;

  List<Map<String, String>> get _reasons => [
        {'code': 'SPAM', 'label': AppTheme.tr('Spam / Quảng cáo rác', 'Spam / Unwanted promotion')},
        {'code': 'HARASSMENT', 'label': AppTheme.tr('Quấy rối / Xúc phạm / Ngôn từ thô tục', 'Harassment / Abusive language')},
        {'code': 'SCAM', 'label': AppTheme.tr('Lừa đảo / Giả mạo', 'Scam / Impersonation')},
        {'code': 'SEXUAL', 'label': AppTheme.tr('Nội dung nhạy cảm / Phản cảm', 'Inappropriate / Explicit content')},
        {'code': 'VIOLENCE', 'label': AppTheme.tr('Bạo lực / Đe dọa / Nguy hiểm', 'Violence / Threats')},
        {'code': 'OTHER', 'label': AppTheme.tr('Lý do khác', 'Other reason')},
      ];

  @override
  void dispose() {
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_isSubmitting) return;
    setState(() => _isSubmitting = true);
    final res = await ModerationService().submitReport(
      targetType: widget.targetType,
      targetId: widget.targetId,
      targetUserId: widget.targetUserId,
      conversationId: widget.conversationId,
      reasonCode: _selectedReason,
      note: _noteCtrl.text.trim(),
    );
    if (!mounted) return;
    setState(() => _isSubmitting = false);

    if (res['success'] == true) {
      Navigator.of(context).pop(true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppTheme.tr(
              res['message']?.toString() ?? 'Cảm ơn bạn đã báo cáo. Chúng tôi sẽ xem xét trong vòng 24 giờ.',
              'Thank you for reporting. Our team will review this within 24 hours.',
            ),
          ),
          backgroundColor: AppTheme.emeraldSuccess,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['error']?.toString() ?? AppTheme.tr('Không thể gửi báo cáo', 'Could not submit report')),
          backgroundColor: AppTheme.roseDanger,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDarkMode;
    final bg = isDark ? const Color(0xFF141B29) : Colors.white;
    final cardBg = isDark ? const Color(0xFF1B2436) : const Color(0xFFF8FAFC);
    final border = isDark ? const Color(0xFF283244) : const Color(0xFFE2E8F0);
    final textCol = isDark ? Colors.white : const Color(0xFF0F172A);
    final subCol = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        border: Border(top: BorderSide(color: border)),
      ),
      padding: EdgeInsets.fromLTRB(18, 12, 18, 16 + bottomInset),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: subCol.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppTheme.roseDanger.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.flag_rounded, color: AppTheme.roseDanger, size: 20),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title,
                          style: TextStyle(color: textCol, fontSize: 16, fontWeight: FontWeight.w700),
                        ),
                        if (widget.subtitle != null && widget.subtitle!.isNotEmpty)
                          Text(
                            widget.subtitle!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: subCol, fontSize: 12),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                AppTheme.tr(
                  'Chọn lý do báo cáo. Đội ngũ Austec sẽ xem xét và xử lý trong vòng 24 giờ:',
                  'Select a reason. Austec moderation team will review within 24 hours:',
                ),
                style: TextStyle(color: subCol, fontSize: 12.5, height: 1.35),
              ),
              const SizedBox(height: 10),
              ..._reasons.map((item) {
                final selected = _selectedReason == item['code'];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 7),
                  child: InkWell(
                    onTap: () => setState(() => _selectedReason = item['code']!),
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                      decoration: BoxDecoration(
                        color: selected ? AppTheme.roseDanger.withValues(alpha: 0.1) : cardBg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: selected ? AppTheme.roseDanger : border,
                          width: selected ? 1.3 : 1,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            selected ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
                            color: selected ? AppTheme.roseDanger : subCol,
                            size: 19,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              item['label']!,
                              style: TextStyle(
                                color: textCol,
                                fontSize: 13.5,
                                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }),
              const SizedBox(height: 6),
              TextField(
                controller: _noteCtrl,
                maxLines: 2,
                maxLength: 400,
                style: TextStyle(color: textCol, fontSize: 13),
                decoration: InputDecoration(
                  hintText: AppTheme.tr('Ghi chú thêm (không bắt buộc)...', 'Additional details (optional)...'),
                  hintStyle: TextStyle(color: subCol, fontSize: 12.5),
                  filled: true,
                  fillColor: cardBg,
                  counterStyle: TextStyle(color: subCol, fontSize: 10.5),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: border),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: AppTheme.roseDanger),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 46,
                child: ElevatedButton.icon(
                  onPressed: _isSubmitting ? null : _submit,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.roseDanger,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
                    elevation: 0,
                  ),
                  icon: _isSubmitting
                      ? const SizedBox(
                          width: 17,
                          height: 17,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.send_rounded, size: 17),
                  label: Text(
                    _isSubmitting
                        ? AppTheme.tr('Đang gửi...', 'Submitting...')
                        : AppTheme.tr('Gửi báo cáo vi phạm', 'Submit Report'),
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

