part of '../appointments_screen.dart';

extension _AppointmentsCalendarViews on _AppointmentsScreenState {
  // 1. Visão de Calendário Mensal Google Calendar Style
  Widget _buildMonthCalendarView(List<AppointmentEntry> allAppts) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final year = _selectedDate.year;
    final month = _selectedDate.month;
    final firstDayOfMonth = DateTime(year, month, 1);
    final daysInMonth = DateTime(year, month + 1, 0).day;
    final startingWeekday =
        firstDayOfMonth.weekday % 7; // 0 = Domingo, 1 = Segunda...

    final Map<int, List<AppointmentEntry>> apptsByDay = {};
    for (int day = 1; day <= daysInMonth; day++) {
      final cellDate = DateTime(year, month, day);
      final matches =
          allAppts
              .where(
                (a) =>
                    a.deletedAt == null &&
                    MinistrySchedulePolicy.spansDay(a, cellDate),
              )
              .toList()
            ..sort((a, b) => a.startTime.compareTo(b.startTime));
      if (matches.isNotEmpty) {
        apptsByDay[day] = matches;
      }
    }

    final selectedDayAppts = apptsByDay[_selectedDate.day] ?? [];
    final selectedOfficialBanners = selectedDayAppts
        .where(MinistrySchedulePolicy.isOfficialBanner)
        .toList();
    final selectedRegularAppts = selectedDayAppts
        .where((a) => !MinistrySchedulePolicy.isOfficialBanner(a))
        .toList();
    final holidaysOnSelectedDay = BrazilHolidays.onDay(_selectedDate);
    final holidaysByDay = {
      for (final h in BrazilHolidays.inRange(
        DateTime(year, month, 1),
        DateTime(year, month, daysInMonth),
      ))
        h.date.day,
    };

    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Cabeçalho dos dias da semana
              Container(
                color: isDark ? const Color(0xFF1E293B) : Colors.grey.shade100,
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    const Expanded(
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'DOM',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 11,
                              color: AppTheme.alertRed,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'SEG',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 11,
                              color: isDark
                                  ? const Color(0xFFCBD5E1)
                                  : AppTheme.textMuted,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'TER',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 11,
                              color: isDark
                                  ? const Color(0xFFCBD5E1)
                                  : AppTheme.textMuted,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'QUA',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 11,
                              color: isDark
                                  ? const Color(0xFFCBD5E1)
                                  : AppTheme.textMuted,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'QUI',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 11,
                              color: isDark
                                  ? const Color(0xFFCBD5E1)
                                  : AppTheme.textMuted,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'SEX',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 11,
                              color: isDark
                                  ? const Color(0xFFCBD5E1)
                                  : AppTheme.textMuted,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'SÁB',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 11,
                              color: isDark
                                  ? const Color(0xFF93C5FD)
                                  : AppTheme.primaryBlue,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Grade 7 colunas Google Calendar Style
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 7,
                  mainAxisExtent:
                      72 *
                      MediaQuery.textScalerOf(context)
                          .scale(1.0)
                          .clamp(1.0, 2.0),
                  crossAxisSpacing: 3,
                  mainAxisSpacing: 3,
                ),
                itemCount: 42,
                itemBuilder: (context, index) {
                  final dayNumber = index - startingWeekday + 1;
                  final isCurrentMonth =
                      dayNumber >= 1 && dayNumber <= daysInMonth;

                  if (!isCurrentMonth) {
                    return const SizedBox.shrink();
                  }

                  final cellDate = DateTime(year, month, dayNumber);
                  final isSelected =
                      cellDate.day == _selectedDate.day &&
                      cellDate.month == _selectedDate.month &&
                      cellDate.year == _selectedDate.year;
                  final isToday =
                      cellDate.day == DateTime.now().day &&
                      cellDate.month == DateTime.now().month &&
                      cellDate.year == DateTime.now().year;
                  final dayAppts = apptsByDay[dayNumber] ?? [];
                  final dayOfficialBanners = dayAppts
                      .where(MinistrySchedulePolicy.isOfficialBanner)
                      .toList();
                  final dayRegularAppts = dayAppts
                      .where((a) => !MinistrySchedulePolicy.isOfficialBanner(a))
                      .toList();
                  final isHoliday = holidaysByDay.contains(dayNumber);

                  return InkWell(
                    onTap: () {
                      _updateState(() => _selectedDate = cellDate);
                    },
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 3,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? (isDark
                                  ? const Color(0xFF3B82F6)
                                        .withValues(alpha: 0.25)
                                  : AppTheme.primaryBlue.withValues(
                                      alpha: 0.12,
                                    ))
                            : (isDark ? const Color(0xFF1E293B) : Colors.white),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: isSelected
                              ? (isDark
                                    ? const Color(0xFF60A5FA)
                                    : AppTheme.primaryBlue)
                              : isToday
                              ? AppTheme.accentTeal
                              : (isDark
                                    ? const Color(0xFF334155)
                                    : Colors.grey.shade200),
                          width: isSelected || isToday ? 2.0 : 1.0,
                        ),
                      ),
                      child: Builder(
                        builder: (context) {
                          final textScale = MediaQuery.textScalerOf(context)
                              .scale(1.0);
                          final int maxVisibleAppts = textScale >= 1.6
                              ? 0
                              : textScale >= 1.25
                              ? 1
                              : 2;
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                        vertical: 1,
                                      ),
                                      decoration: isToday
                                          ? BoxDecoration(
                                              color: isDark
                                                  ? const Color(0xFF3B82F6)
                                                  : AppTheme.primaryBlue,
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            )
                                          : null,
                                      child: Text(
                                        '$dayNumber',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: isSelected || isToday
                                              ? FontWeight.bold
                                              : FontWeight.w600,
                                          color: isToday
                                              ? Colors.white
                                              : (index % 7 == 0
                                                    ? AppTheme.alertRed
                                                    : (isDark
                                                          ? Colors.white
                                                          : AppTheme.textDark)),
                                        ),
                                      ),
                                    ),
                                    if (isHoliday) ...[
                                      const SizedBox(width: 4),
                                      const Icon(
                                        Icons.celebration_outlined,
                                        size: 12,
                                        color: Color(0xFFB45309),
                                      ),
                                    ] else if (dayOfficialBanners
                                        .isNotEmpty) ...[
                                      const SizedBox(width: 4),
                                      const Icon(
                                        Icons.campaign_rounded,
                                        size: 11,
                                        color: Color(0xFF7C3AED),
                                      ),
                                    ],
                                    if (maxVisibleAppts == 0 &&
                                        dayRegularAppts.isNotEmpty) ...[
                                      const SizedBox(width: 4),
                                      Text(
                                        '+${dayRegularAppts.length}',
                                        style: TextStyle(
                                          fontSize: 8.5,
                                          fontWeight: FontWeight.bold,
                                          color: isDark
                                              ? const Color(0xFF94A3B8)
                                              : const Color(0xFF64748B),
                                        ),
                                      ),
                                    ] else if (dayRegularAppts.length >
                                        maxVisibleAppts) ...[
                                      const SizedBox(width: 4),
                                      Text(
                                        '+${dayRegularAppts.length - maxVisibleAppts}',
                                        style: TextStyle(
                                          fontSize: 8.5,
                                          fontWeight: FontWeight.bold,
                                          color: isDark
                                              ? const Color(0xFF94A3B8)
                                              : const Color(0xFF64748B),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              if (dayOfficialBanners.isNotEmpty)
                                Container(
                                  margin: const EdgeInsets.only(top: 1.5),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 3,
                                    vertical: 1,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(
                                      0xFF7C3AED,
                                    ).withValues(alpha: isDark ? 0.55 : 0.85),
                                    borderRadius: BorderRadius.circular(3),
                                  ),
                                  child: Text(
                                    dayOfficialBanners.first.title.replaceFirst(
                                      RegExp(
                                        r'^\[Evento Teocr[aá]tico\]\s*',
                                        caseSensitive: false,
                                      ),
                                      '',
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 7.5,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              const SizedBox(height: 1),
                              Expanded(
                                child: ClipRect(
                                  child: dayRegularAppts.isEmpty
                                      ? const SizedBox.shrink()
                                      : maxVisibleAppts == 0
                                      ? Align(
                                          alignment: Alignment.topLeft,
                                          child: Padding(
                                            padding: const EdgeInsets.only(
                                              top: 2,
                                            ),
                                            child: Wrap(
                                              spacing: 2.5,
                                              runSpacing: 2,
                                              children: [
                                                for (final a
                                                    in dayRegularAppts.take(4))
                                                  Container(
                                                    width: 5.5,
                                                    height: 5.5,
                                                    decoration: BoxDecoration(
                                                      color:
                                                          _AppointmentsScreenState._getAppointmentActivityColor(
                                                            a,
                                                          ),
                                                      shape: BoxShape.circle,
                                                    ),
                                                  ),
                                                if (dayRegularAppts.length > 4)
                                                  Text(
                                                    '+${dayRegularAppts.length - 4}',
                                                    style: TextStyle(
                                                      fontSize: 7.5,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      color: isDark
                                                          ? const Color(
                                                              0xFF94A3B8,
                                                            )
                                                          : const Color(
                                                              0xFF64748B,
                                                            ),
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                        )
                                      : SingleChildScrollView(
                                          physics:
                                              const NeverScrollableScrollPhysics(),
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.stretch,
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              for (final a
                                                  in dayRegularAppts.take(
                                                    maxVisibleAppts,
                                                  ))
                                                Builder(
                                                  builder: (context) {
                                                    final color =
                                                        _AppointmentsScreenState._getAppointmentActivityColor(
                                                          a,
                                                        );
                                                    final timeStr =
                                                        AppDateUtils.formatTime(
                                                          a.startTime,
                                                        );
                                                    return Container(
                                                      margin:
                                                          const EdgeInsets.only(
                                                            top: 2,
                                                          ),
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                            horizontal: 3,
                                                            vertical: 1,
                                                          ),
                                                      decoration: BoxDecoration(
                                                        color: color.withValues(
                                                          alpha: isDark
                                                              ? 0.35
                                                              : 0.15,
                                                        ),
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              3,
                                                            ),
                                                        border: Border.all(
                                                          color: color
                                                              .withValues(
                                                                alpha: 0.6,
                                                              ),
                                                          width: 0.6,
                                                        ),
                                                      ),
                                                      child: Row(
                                                        children: [
                                                          Flexible(
                                                            child: Text(
                                                              timeStr,
                                                              style: TextStyle(
                                                                fontSize: 8.5,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .bold,
                                                                color: isDark
                                                                    ? color.withValues(
                                                                        alpha:
                                                                            0.95,
                                                                      )
                                                                    : color,
                                                              ),
                                                              maxLines: 1,
                                                              overflow:
                                                                  TextOverflow
                                                                      .ellipsis,
                                                            ),
                                                          ),
                                                          const SizedBox(
                                                            width: 2,
                                                          ),
                                                          Expanded(
                                                            child: Text(
                                                              a.title,
                                                              style: TextStyle(
                                                                fontSize: 8.5,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w600,
                                                                color: isDark
                                                                    ? Colors
                                                                          .white
                                                                    : AppTheme
                                                                          .textDark,
                                                              ),
                                                              maxLines: 1,
                                                              overflow:
                                                                  TextOverflow
                                                                      .ellipsis,
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    );
                                                  },
                                                ),
                                            ],
                                          ),
                                        ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  );
                },
              ),

              const Divider(height: 1),

              // Painel Inferior: Lista de compromissos do dia selecionado
              Container(
                color: isDark ? const Color(0xFF0F172A) : Colors.white,
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 88),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            'Compromissos em ${AppDateUtils.formatDate(_selectedDate)}',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                              color: isDark ? Colors.white : AppTheme.textDark,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        TextButton.icon(
                          icon: const Icon(Icons.add, size: 16),
                          label: const Text(
                            'Novo',
                            style: TextStyle(fontSize: 12),
                          ),
                          onPressed: () => _showNewAppointmentModal(
                            context,
                            initialDateTime: _selectedDate,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (holidaysOnSelectedDay.isNotEmpty) ...[
                      ...holidaysOnSelectedDay.map(
                        (h) => Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: isDark
                                ? const Color(0xFF3B2F0B)
                                : const Color(0xFFFEF3C7),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isDark
                                  ? const Color(0xFF92600A)
                                  : const Color(0xFFF59E0B),
                            ),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.celebration_outlined,
                                size: 18,
                                color: Color(0xFFB45309),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Feriado: ${h.name}',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF92400E),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    if (selectedOfficialBanners.isNotEmpty) ...[
                      ...selectedOfficialBanners.map(
                        (banner) => InkWell(
                          onTap: () => _showAppointmentActions(context, banner),
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            width: double.infinity,
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? const Color(0xFF5B21B6)
                                        .withValues(alpha: 0.35)
                                  : const Color(0xFFF3E8FF),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: isDark
                                    ? const Color(0xFFA78BFA)
                                    : const Color(0xFF7C3AED),
                              ),
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.campaign_rounded,
                                  size: 18,
                                  color: Color(0xFF7C3AED),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        banner.title.replaceFirst(
                                          RegExp(
                                            r'^\[Evento Teocr[aá]tico\]\s*',
                                            caseSensitive: false,
                                          ),
                                          '',
                                        ),
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                          color: isDark
                                              ? const Color(0xFFDDD6FE)
                                              : const Color(0xFF5B21B6),
                                        ),
                                      ),
                                      Text(
                                        'Evento oficial (${AppDateUtils.formatDate(banner.startTime)} – ${AppDateUtils.formatDate(banner.endTime)}) • Permite outros agendamentos no dia',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: isDark
                                              ? const Color(0xFFC4B5FD)
                                              : const Color(0xFF6D28D9),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const Icon(Icons.more_vert, size: 18),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                    if (selectedRegularAppts.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF1E293B)
                              : Colors.grey.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: isDark
                                ? const Color(0xFF334155)
                                : Colors.grey.shade200,
                          ),
                        ),
                        child: const Center(
                          child: Text(
                            'Nenhum compromisso agendado para esta data.',
                            style: TextStyle(
                              color: AppTheme.textMuted,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      )
                    else
                      ...selectedRegularAppts.map((appt) {
                        final isDone = appt.status == 'realizado';
                        final color =
                            _AppointmentsScreenState._getAppointmentActivityColor(
                              appt,
                            );
                        final isBlock =
                            MinistrySchedulePolicy.canHoldFittedActivities(
                              appt,
                            );
                        final cap = isBlock
                            ? MinistrySchedulePolicy.blockCapacity(
                                appt,
                                allAppts,
                              )
                            : null;
                        final fittedCount = isBlock
                            ? MinistrySchedulePolicy.childrenOfBlock(
                                appt,
                                allAppts,
                              ).length
                            : 0;

                        return Card(
                          elevation: 1,
                          margin: const EdgeInsets.only(bottom: 8),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                            side: BorderSide(
                              color: isDark
                                  ? const Color(0xFF334155)
                                  : Colors.grey.shade200,
                            ),
                          ),
                          child: ListTile(
                            leading: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: color.withValues(
                                  alpha: isDark ? 0.25 : 0.12,
                                ),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: color.withValues(alpha: 0.5),
                                ),
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      AppDateUtils.formatTime(appt.startTime),
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 12,
                                        color: color,
                                      ),
                                    ),
                                    Text(
                                      '${appt.durationMinutes}m',
                                      style: TextStyle(
                                        fontSize: 9,
                                        color: isDark
                                            ? const Color(0xFFCBD5E1)
                                            : AppTheme.textMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            title: Text(
                              appt.title,
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                                decoration: isDone
                                    ? TextDecoration.lineThrough
                                    : null,
                              ),
                            ),
                            subtitle: Text(
                              cap != null
                                  ? 'Bloco: ${cap.totalMinutes ~/ 60}h${cap.totalMinutes % 60 > 0 ? "${cap.totalMinutes % 60}m" : ""} • $fittedCount encaixado(s) • ${cap.remainingMinutes}m livres'
                                  : (appt.locationNotes ??
                                        'Status: ${appt.status}'),
                              style: TextStyle(
                                fontSize: 12,
                                color: isDark
                                    ? const Color(0xFF94A3B8)
                                    : AppTheme.textMuted,
                              ),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (isBlock)
                                  IconButton(
                                    icon: const Icon(
                                      Icons.playlist_add,
                                      size: 20,
                                      color: AppTheme.primaryBlue,
                                    ),
                                    tooltip: 'Encaixar Revisitas / Atividades',
                                    onPressed: () =>
                                        _showBlockFittingModal(context, appt),
                                  ),
                                IconButton(
                                  icon: const Icon(Icons.more_vert, size: 20),
                                  onPressed: () =>
                                      _showAppointmentActions(context, appt),
                                ),
                              ],
                            ),
                          ),
                        );
                      }),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // 2. Visão de Calendário Semanal
  Widget _buildWeekCalendarView(List<AppointmentEntry> allAppts) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final monday = _selectedDate.subtract(
      Duration(days: (_selectedDate.weekday - 1) % 7),
    );
    final weekDays = List.generate(7, (i) => monday.add(Duration(days: i)));

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 88),
      itemCount: 7,
      itemBuilder: (context, index) {
        final day = weekDays[index];
        final isToday =
            day.day == DateTime.now().day &&
            day.month == DateTime.now().month &&
            day.year == DateTime.now().year;
        final dayAppts =
            allAppts
                .where(
                  (a) =>
                      a.deletedAt == null &&
                      MinistrySchedulePolicy.spansDay(a, day),
                )
                .toList()
              ..sort((a, b) => a.startTime.compareTo(b.startTime));
        final dayBanners = dayAppts
            .where(MinistrySchedulePolicy.isOfficialBanner)
            .toList();
        final dayRegular = dayAppts
            .where((a) => !MinistrySchedulePolicy.isOfficialBanner(a))
            .toList();

        const weekdayNames = [
          'Segunda',
          'Terça',
          'Quarta',
          'Quinta',
          'Sexta',
          'Sábado',
          'Domingo',
        ];

        return Container(
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E293B) : Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isToday
                  ? AppTheme.accentTeal
                  : (isDark
                        ? const Color(0xFF334155)
                        : const Color(0xFFE2E8F0)),
              width: isToday ? 2.0 : 1.0,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: isToday
                      ? (isDark
                            ? const Color(0xFF3B82F6).withValues(alpha: 0.25)
                            : AppTheme.primaryBlue.withValues(alpha: 0.1))
                      : (isDark
                            ? const Color(0xFF0F172A)
                            : const Color(0xFFF8FAFC)),
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(9),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${weekdayNames[index]} • ${AppDateUtils.formatDate(day)}',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                          color: isToday
                              ? AppTheme.primaryBlue
                              : (isDark ? Colors.white : AppTheme.textDark),
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        '${dayAppts.length} compromisso(s)',
                        style: TextStyle(
                          fontSize: 11,
                          color: isDark
                              ? const Color(0xFF94A3B8)
                              : AppTheme.textMuted,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              if (dayBanners.isNotEmpty)
                ...dayBanners.map(
                  (b) => InkWell(
                    onTap: () => _showAppointmentActions(context, b),
                    child: Container(
                      width: double.infinity,
                      margin: const EdgeInsets.fromLTRB(10, 8, 10, 0),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xFF5B21B6).withValues(alpha: 0.35)
                            : const Color(0xFFF3E8FF),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: const Color(0xFF7C3AED).withValues(alpha: 0.6),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.campaign_rounded,
                            size: 16,
                            color: Color(0xFF7C3AED),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              b.title.replaceFirst(
                                RegExp(
                                  r'^\[Evento Teocr[aá]tico\]\s*',
                                  caseSensitive: false,
                                ),
                                '',
                              ),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: isDark
                                    ? const Color(0xFFDDD6FE)
                                    : const Color(0xFF5B21B6),
                              ),
                            ),
                          ),
                          const Text(
                            'Faixa oficial',
                            style: TextStyle(
                              fontSize: 10,
                              color: Color(0xFF7C3AED),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (dayRegular.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text(
                    'Nenhum compromisso',
                    style: TextStyle(fontSize: 12, color: AppTheme.textMuted),
                  ),
                )
              else
                ...dayRegular.map((appt) {
                  final color =
                      _AppointmentsScreenState._getAppointmentActivityColor(
                        appt,
                      );
                  return ListTile(
                    dense: true,
                    leading: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: isDark ? 0.3 : 0.15),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        AppDateUtils.formatTime(appt.startTime),
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 11,
                          color: color,
                        ),
                      ),
                    ),
                    title: Text(
                      appt.title,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                    subtitle: appt.locationNotes != null
                        ? Text(
                            appt.locationNotes!,
                            style: const TextStyle(fontSize: 11),
                          )
                        : null,
                    trailing: IconButton(
                      icon: const Icon(Icons.more_vert, size: 18),
                      onPressed: () => _showAppointmentActions(context, appt),
                    ),
                  );
                }),
            ],
          ),
        );
      },
    );
  }

  // 3. Visão de Calendário Diário por Hora
  Widget _buildDayHourlyGridView(List<AppointmentEntry> allAppts) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dayAppts = allAppts
        .where(
          (a) =>
              a.deletedAt == null &&
              MinistrySchedulePolicy.spansDay(a, _selectedDate),
        )
        .toList();
    final dayBanners = dayAppts
        .where(MinistrySchedulePolicy.isOfficialBanner)
        .toList();
    final timedDayAppts = dayAppts
        .where((a) => !MinistrySchedulePolicy.isOfficialBanner(a))
        .toList();

    return SingleChildScrollView(
      controller: _timeScrollController,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: Column(
            children: [
              if (dayBanners.isNotEmpty) ...[
                for (final b in dayBanners)
                  InkWell(
                    onTap: () => _showAppointmentActions(context, b),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xFF5B21B6).withValues(alpha: 0.35)
                            : const Color(0xFFF3E8FF),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF7C3AED)),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.campaign_rounded,
                            size: 18,
                            color: Color(0xFF7C3AED),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${b.title.replaceFirst(RegExp(r'^\[Evento Teocr[aá]tico\]\s*', caseSensitive: false), '')} (${AppDateUtils.formatDate(b.startTime)} – ${AppDateUtils.formatDate(b.endTime)})',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: isDark
                                    ? const Color(0xFFDDD6FE)
                                    : const Color(0xFF5B21B6),
                              ),
                            ),
                          ),
                          const Icon(Icons.more_vert, size: 16),
                        ],
                      ),
                    ),
                  ),
              ],
              ...List.generate(16, (i) {
                final hour = 7 + i; // 07:00 às 22:00
                final hourStart = DateTime(
                  _selectedDate.year,
                  _selectedDate.month,
                  _selectedDate.day,
                  hour,
                  0,
                );
                final hourEnd = hourStart.add(const Duration(hours: 1));

                final inThisHour = timedDayAppts
                    .where(
                      (a) =>
                          a.startTime.isBefore(hourEnd) &&
                          a.endTime.isAfter(hourStart),
                    )
                    .toList();

                return Container(
                  height: 60,
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: isDark
                            ? const Color(0xFF334155)
                            : const Color(0xFFE2E8F0),
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 50,
                        child: Text(
                          '${hour.toString().padLeft(2, '0')}:00',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: isDark
                                ? const Color(0xFF94A3B8)
                                : AppTheme.textMuted,
                          ),
                        ),
                      ),
                      const VerticalDivider(width: 1),
                      Expanded(
                        child: inThisHour.isEmpty
                            ? InkWell(
                                onTap: () {
                                  _showNewAppointmentModal(
                                    context,
                                    initialDateTime: DateTime(
                                      _selectedDate.year,
                                      _selectedDate.month,
                                      _selectedDate.day,
                                      hour,
                                      0,
                                    ),
                                  );
                                },
                                child: const SizedBox.expand(),
                              )
                            : ListView.builder(
                                scrollDirection: Axis.horizontal,
                                itemCount: inThisHour.length,
                                itemBuilder: (ctx, idx) {
                                  final appt = inThisHour[idx];
                                  final color =
                                      _AppointmentsScreenState._getAppointmentActivityColor(
                                        appt,
                                      );
                                  return InkWell(
                                    onTap: () =>
                                        _showAppointmentActions(context, appt),
                                    child: Container(
                                      margin: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                        vertical: 4,
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 6,
                                      ),
                                      decoration: BoxDecoration(
                                        color: color.withValues(
                                          alpha: isDark ? 0.35 : 0.15,
                                        ),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: color.withValues(alpha: 0.6),
                                        ),
                                      ),
                                      child: Center(
                                        child: Text(
                                          '${AppDateUtils.formatTime(appt.startTime)} ${appt.title}',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.bold,
                                            color: isDark
                                                ? Colors.white
                                                : color,
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
                );
              }),
            ],
          ),
        ),
      ),
    );
  }

  // 4. Visão em Lista Linear
  Widget _buildListView(
    List<AppointmentEntry> allAppts, {
    bool isWide = false,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final activeAppts =
        allAppts
            .where((a) => a.deletedAt == null && a.status != 'cancelado')
            .toList()
          ..sort((a, b) => a.startTime.compareTo(b.startTime));

    if (activeAppts.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.event_note, size: 56, color: Colors.grey.shade400),
              const SizedBox(height: 12),
              const Text(
                'Nenhum compromisso cadastrado na agenda.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppTheme.textMuted, fontSize: 15),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
      itemCount: activeAppts.length,
      itemBuilder: (context, index) {
        final appt = activeAppts[index];
        final isDone = appt.status == 'realizado';
        final isSelected = isWide && _selectedAppointmentId == appt.id;
        final color = _AppointmentsScreenState._getAppointmentActivityColor(
          appt,
        );

        return Semantics(
          container: true,
          selected: isSelected,
          button: true,
          label:
              '${appt.title}, ${AppDateUtils.formatDateTime(appt.startTime)}',
          child: Card(
            elevation: 1,
            margin: const EdgeInsets.only(bottom: 8),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: isSelected
                  ? const BorderSide(color: AppTheme.primaryBlue, width: 2)
                  : BorderSide(
                      color: isDark
                          ? const Color(0xFF334155)
                          : const Color(0xFFE2E8F0),
                    ),
            ),
            child: ListTile(
              onTap: isWide
                  ? () => _updateState(() => _selectedAppointmentId = appt.id)
                  : () => _showAppointmentActions(context, appt),
              leading: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: isDark ? 0.3 : 0.12),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: color.withValues(alpha: 0.5)),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        AppDateUtils.formatTime(appt.startTime),
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                          color: color,
                        ),
                      ),
                      Text(
                        '${appt.durationMinutes}m',
                        style: TextStyle(
                          fontSize: 10,
                          color: isDark
                              ? const Color(0xFF94A3B8)
                              : AppTheme.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              title: Text(
                appt.title,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                  decoration: isDone ? TextDecoration.lineThrough : null,
                ),
              ),
              subtitle: Text(
                '${AppDateUtils.formatDate(appt.startTime)} • ${appt.locationNotes ?? appt.status}',
                style: TextStyle(
                  fontSize: 12,
                  color: isDark ? const Color(0xFF94A3B8) : AppTheme.textMuted,
                ),
              ),
              trailing: Semantics(
                button: true,
                label: 'Mais opções para ${appt.title}',
                child: IconButton(
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  icon: const Icon(Icons.more_vert, size: 20),
                  onPressed: () => _showAppointmentActions(context, appt),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  static List<AppointmentEntry> _appointmentsWithTasksAndProjects(
    List<AppointmentEntry> appointments,
    List<TaskEntry> tasks,
    List<ProjectEntry> projects,
  ) {
    final taskAppts = <AppointmentEntry>[];
    for (final task in tasks) {
      if (task.dueDate == null ||
          task.status == 'completed' ||
          task.status == 'cancelled') {
        continue;
      }
      final due = task.dueDate!;
      final start = (due.hour != 0 || due.minute != 0)
          ? due
          : DateTime(due.year, due.month, due.day, 9, 0);
      final end = start.add(const Duration(hours: 1));
      taskAppts.add(
        AppointmentEntry(
          id: 'task:${task.id}',
          title: '📋 ${task.title}',
          startTime: start,
          endTime: end,
          durationMinutes: 60,
          status: 'planejado',
          locationNotes:
              'Prazo de Tarefa • Prioridade: ${task.priority}${task.description != null ? "\n${task.description}" : ""}',
          isProvisional: false,
          createdAt: task.createdAt,
          updatedAt: task.updatedAt,
          revision: task.revision,
        ),
      );
    }

    final projectAppts = <AppointmentEntry>[];
    for (final project in projects) {
      if (project.targetDate == null ||
          project.status == 'completed' ||
          project.status == 'archived') {
        continue;
      }
      final target = project.targetDate!;
      final start = (target.hour != 0 || target.minute != 0)
          ? target
          : DateTime(target.year, target.month, target.day, 10, 0);
      final end = start.add(const Duration(hours: 1));
      projectAppts.add(
        AppointmentEntry(
          id: 'project:${project.id}',
          title: '🎯 ${project.name}',
          startTime: start,
          endTime: end,
          durationMinutes: 60,
          status: 'planejado',
          locationNotes:
              'Prazo do Projeto${project.description != null ? "\n${project.description}" : ""}',
          isProvisional: false,
          createdAt: project.createdAt,
          updatedAt: project.updatedAt,
          revision: project.revision,
        ),
      );
    }

    return [...appointments, ...taskAppts, ...projectAppts];
  }

  Widget _buildSplitCalendarView(
    List<AppointmentEntry> activeAppts,
    bool isDark,
  ) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 3,
          child: _viewMode == 'Mês'
              ? _buildMonthCalendarView(activeAppts)
              : _buildWeekCalendarView(activeAppts),
        ),
        VerticalDivider(
          width: 1,
          thickness: 1,
          color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
        ),
        SizedBox(
          width: 380,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                color: isDark
                    ? const Color(0xFF1E293B)
                    : const Color(0xFFF1F5F9),
                child: Row(
                  children: [
                    const Icon(
                      Icons.calendar_view_day,
                      size: 18,
                      color: AppTheme.primaryBlue,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Agenda do Dia: ${AppDateUtils.formatDate(_selectedDate)}',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(child: _buildDayHourlyGridView(activeAppts)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSplitListView(List<AppointmentEntry> activeAppts, bool isDark) {
    final people = ref.watch(peopleStreamProvider).value ?? [];
    final selectedAppt = _selectedAppointmentId != null
        ? activeAppts.where((a) => a.id == _selectedAppointmentId).firstOrNull
        : null;
    final selectedPerson = selectedAppt?.personId != null
        ? people.where((p) => p.id == selectedAppt!.personId).firstOrNull
        : null;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: 420, child: _buildListView(activeAppts, isWide: true)),
        VerticalDivider(
          width: 1,
          thickness: 1,
          color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
        ),
        Expanded(
          child: selectedAppt != null
              ? AppointmentDetailPane(
                  appt: selectedAppt,
                  person: selectedPerson,
                  onEdit: () =>
                      _showEditAppointmentModal(context, selectedAppt),
                  onFitActivities:
                      MinistrySchedulePolicy.canHoldFittedActivities(
                        selectedAppt,
                      )
                      ? () => _showBlockFittingModal(context, selectedAppt)
                      : null,
                  blockCapacitySummary:
                      MinistrySchedulePolicy.canHoldFittedActivities(
                        selectedAppt,
                      )
                      ? () {
                          final c = MinistrySchedulePolicy.blockCapacity(
                            selectedAppt,
                            activeAppts,
                          );
                          final cnt = MinistrySchedulePolicy.childrenOfBlock(
                            selectedAppt,
                            activeAppts,
                          ).length;
                          return '${c.usedMinutes}m encaixados ($cnt atividade(s)) • ${c.remainingMinutes}m livres de ${c.totalMinutes}m';
                        }()
                      : null,
                  onReschedule: () =>
                      _showRescheduleModal(context, selectedAppt),
                  onMarkDone: () async {
                    final repo = ref.read(repositoryProvider);
                    await repo.updateAppointment(
                      selectedAppt.copyWith(status: 'realizado'),
                    );
                  },
                  onCancelPlanB: () =>
                      _cancelAndShowPlanB(context, selectedAppt),
                  onOpenPersonProfile: selectedAppt.personId != null
                      ? () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => PersonDetailScreen(
                                personId: selectedAppt.personId!,
                              ),
                            ),
                          );
                        }
                      : null,
                  onAddToGoogleCalendar: () =>
                      _exportToGoogleCalendar(selectedAppt),
                  onDelete: () =>
                      _confirmAndDeleteAppointment(context, selectedAppt),
                )
              : AppointmentPlaceholderPane(isDark: isDark),
        ),
      ],
    );
  }
}
