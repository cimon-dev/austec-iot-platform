import 'package:flutter/material.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/network/api_client.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/services/iot_gateway_client.dart';
import '../domain/entities/chat_device_item.dart';

class SupportTicketFormSheet extends StatefulWidget {
  final ChatDeviceItem? selectedDevice;
  final Function(String ticketId) onSubmitSuccess;
  const SupportTicketFormSheet({super.key, this.selectedDevice, required this.onSubmitSuccess});

  @override
  State<SupportTicketFormSheet> createState() => _SupportTicketFormSheetState();
}

class _SupportTicketFormSheetState extends State<SupportTicketFormSheet> {
  final TextEditingController _descController = TextEditingController();
  String _selectedType = "TECHNICAL";
  String _selectedReplyChannel = "PUSH";
  bool _isSubmitting = false;
  String? _errorMsg;

  Map<String, String> get _typeLabels => {
        "TECHNICAL": AppTheme.tr("Sự cố kỹ thuật / Thiết bị không chạy", "Technical issue / Device malfunction"),
        "SETUP": AppTheme.tr("Hướng dẫn cài đặt & Thêm thành viên", "Setup guide & Family sharing"),
        "WARRANTY": AppTheme.tr("Bảo hành linh kiện / Đổi mới", "Warranty / Replacement"),
        "RENEWAL": AppTheme.tr("Gia hạn gói dịch vụ 12/24 tháng", "Service renewal (12/24 months)"),
        "FEEDBACK": AppTheme.tr("Góp ý chất lượng dịch vụ", "Service feedback"),
      };

  @override
  void dispose() {
    _descController.dispose();
    super.dispose();
  }

  Future<void> _submitRequest() async {
    if (_isSubmitting) return;
    final desc = _descController.text.trim();
    if (desc.isEmpty) {
      setState(() => _errorMsg = AppTheme.tr(
            "Vui lòng nhập mô tả vấn đề bạn cần hỗ trợ!",
            "Please describe the issue you need help with!",
          ));
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMsg = null;
    });

    final ticketId = "REQ-${DateTime.now().millisecondsSinceEpoch.toString().substring(7)}";
    final user = AuthService().currentUser;
    final dev = widget.selectedDevice ??
        (IoTGatewayClient().devices.isNotEmpty ? IoTGatewayClient().devices.first : null);

    try {
      final res = await ApiClient().post('/api/cskh/requests', body: {
        'id': ticketId,
        'customerId': user?.id ?? '',
        'customerName': user?.fullName ?? '',
        'customerPhone': user?.phoneNumber ?? '',
        'customerEmail': user?.email ?? '',
        'hardwareId': dev is ChatDeviceItem
            ? dev.hardwareId
            : (dev as dynamic)?.hardwareId ?? 'GENERAL_INQUIRY',
        'deviceName': dev is ChatDeviceItem
            ? dev.deviceName
            : (dev as dynamic)?.name ?? AppTheme.tr('Yêu cầu chung', 'General Inquiry'),
        'requestType': _selectedType,
        'description': desc,
        'replyChannel': _selectedReplyChannel,
        'images': [],
        'status': 'PENDING',
      });

      if (!mounted) return;
      setState(() => _isSubmitting = false);

      if (res.success) {
        final savedId = res.data?['request']?['id']?.toString() ?? ticketId;
        Navigator.of(context).pop();
        widget.onSubmitSuccess(savedId);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.emeraldSuccess,
            behavior: SnackBarBehavior.floating,
            content: Text(AppTheme.tr(
              "Đã gửi phiếu hỗ trợ #$savedId thành công!",
              "Support ticket #$savedId submitted successfully!",
            )),
          ),
        );
      } else {
        setState(() => _errorMsg = res.message ??
            AppTheme.tr(
              "Không thể gửi phiếu hỗ trợ. Vui lòng thử lại.",
              "Could not submit support ticket. Please try again.",
            ));
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _errorMsg = AppTheme.tr(
            "Lỗi kết nối máy chủ. Vui lòng kiểm tra mạng và thử lại.",
            "Server connection error. Please check your network and retry.",
          );
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDarkMode;
    final sheetBg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final textCol = AppTheme.dynamicTextPrimary;
    final subCol = AppTheme.dynamicTextSecondary;
    final fieldBg = AppTheme.dynamicSurfaceRaised;
    final borderCol = AppTheme.dynamicCardBorder;

    return Container(
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: borderCol)),
      ),
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    const Icon(Icons.assignment, color: AppTheme.brandBlue, size: 20),
                    const SizedBox(width: 8),
                    Text(
                      AppTheme.tr("GỬI PHIẾU YÊU CẦU HỖ TRỢ", "SUBMIT SUPPORT TICKET"),
                      style: TextStyle(
                        color: textCol,
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ],
                ),
                IconButton(
                  icon: Icon(Icons.close, color: subCol),
                  onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 12),

            if (_errorMsg != null) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: AppTheme.roseDanger.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  _errorMsg!,
                  style: const TextStyle(color: AppTheme.roseDanger, fontSize: 12),
                ),
              ),
            ],

            Text(
              AppTheme.tr("LOẠI YÊU CẦU HỖ TRỢ", "REQUEST CATEGORY"),
              style: const TextStyle(color: AppTheme.brandBlue, fontSize: 10, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: fieldBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: borderCol),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: _selectedType,
                  dropdownColor: isDark ? const Color(0xFF1E293B) : Colors.white,
                  isExpanded: true,
                  style: TextStyle(color: textCol, fontSize: 12),
                  items: _typeLabels.entries.map((e) {
                    return DropdownMenuItem(value: e.key, child: Text(e.value));
                  }).toList(),
                  onChanged: _isSubmitting
                      ? null
                      : (val) {
                          if (val != null) setState(() => _selectedType = val);
                        },
                ),
              ),
            ),
            const SizedBox(height: 14),

            Text(
              AppTheme.tr("MÔ TẢ CHI TIẾT SỰ CỐ / YÊU CẦU *", "ISSUE DESCRIPTION *"),
              style: const TextStyle(color: AppTheme.brandBlue, fontSize: 10, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: _descController,
              enabled: !_isSubmitting,
              maxLines: 3,
              style: TextStyle(color: textCol, fontSize: 12.5),
              decoration: InputDecoration(
                hintText: AppTheme.tr(
                  "Mô tả hiện tượng, mã lỗi hoặc nhu cầu của bạn...",
                  "Describe the issue, error code, or request...",
                ),
                hintStyle: const TextStyle(color: AppTheme.textMuted),
                filled: true,
                fillColor: fieldBg,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                contentPadding: const EdgeInsets.all(12),
              ),
            ),
            const SizedBox(height: 14),

            Text(
              AppTheme.tr("KÊNH PHẢN HỒI MONG MUỐN", "PREFERRED REPLY CHANNEL"),
              style: const TextStyle(color: AppTheme.brandBlue, fontSize: 10, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                _buildChannelOption("PUSH", AppTheme.tr("Thông báo App", "In-App"), Icons.notifications),
                const SizedBox(width: 8),
                _buildChannelOption("PHONE", AppTheme.tr("Gọi điện thoại", "Phone Call"), Icons.phone),
                const SizedBox(width: 8),
                _buildChannelOption("EMAIL", "Email", Icons.email),
              ],
            ),
            const SizedBox(height: 20),

            SizedBox(
              width: double.infinity,
              height: 44,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.brandBlue,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: _isSubmitting ? null : _submitRequest,
                child: _isSubmitting
                    ? Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            AppTheme.tr("Đang gửi phiếu...", "Submitting..."),
                            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold),
                          ),
                        ],
                      )
                    : Text(
                        AppTheme.tr("GỬI PHIẾU HỖ TRỢ NGAY", "SUBMIT SUPPORT TICKET"),
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildChannelOption(String val, String title, IconData icon) {
    final isSelected = _selectedReplyChannel == val;
    return Expanded(
      child: GestureDetector(
        onTap: _isSubmitting ? null : () => setState(() => _selectedReplyChannel = val),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isSelected ? AppTheme.brandBlue.withValues(alpha: 0.15) : AppTheme.dynamicSurfaceRaised,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: isSelected ? AppTheme.brandBlue : AppTheme.dynamicCardBorder),
          ),
          child: Column(
            children: [
              Icon(icon, color: isSelected ? AppTheme.brandBlue : AppTheme.textMuted, size: 16),
              const SizedBox(height: 4),
              Text(
                title,
                style: TextStyle(
                  color: isSelected ? AppTheme.dynamicTextPrimary : AppTheme.dynamicTextSecondary,
                  fontSize: 10,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
