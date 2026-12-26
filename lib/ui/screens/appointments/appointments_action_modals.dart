part of '../appointments_screen.dart';

extension _AppointmentsActionModals on _AppointmentsScreenState {
  void _showNewAppointmentModal(
    BuildContext context, {
    DateTime? initialDateTime,
  }) {
    DateTime chosenDate = initialDateTime ?? _selectedDate;
    TimeOfDay chosenTime = initialDateTime != null
        ? TimeOfDay(hour: initialDateTime.hour, minute: initialDateTime.minute)
        : const TimeOfDay(hour: 14, minute: 0);
    int durationMinutes = 30;
    String? selectedPersonId;
    String appointmentCategory = 'Revisita';
    String recurrence = 'Único';
    int recurrenceCount = 8;
    bool respectAvailability = true;

    showDialog(
      context: context,
      builder: (ctx) => ManagedTextControllers(
        initialTexts: const ['', ''],
        builder: (ctx, ctrls) {
          final titleController = ctrls[0];
          final locationController = ctrls[1];

          return StatefulBuilder(
            builder: (ctx, setDialogState) {
              final start = DateTime(
                chosenDate.year,
                chosenDate.month,
                chosenDate.day,
                chosenTime.hour,
                chosenTime.minute,
              );
              final existingAppts =
                  ref.read(appointmentsStreamProvider).value ?? [];
              final availability = AvailabilityEngine.checkAvailability(
                startTime: start,
                durationMinutes: durationMinutes,
                existingAppointments: existingAppts,
              );

              final people = ref.read(peopleStreamProvider).value ?? [];

              final occurrences = <DateTime>[start];
              if (recurrence != 'Único') {
                for (int i = 1; i < recurrenceCount; i++) {
                  if (recurrence == 'Semanal' || recurrence == 'Toda semana') {
                    occurrences.add(start.add(Duration(days: i * 7)));
                  } else if (recurrence == 'Quinzenal' ||
                      recurrence == 'A cada 15 dias') {
                    occurrences.add(start.add(Duration(days: i * 14)));
                  } else if (recurrence == '2x por semana') {
                    final daysOffset = (i ~/ 2) * 7 + (i % 2 == 1 ? 3 : 0);
                    occurrences.add(start.add(Duration(days: daysOffset)));
                  } else if (recurrence == 'Mensal') {
                    final targetMonth = start.month + i;
                    final yearOffset = (targetMonth - 1) ~/ 12;
                    final month = ((targetMonth - 1) % 12) + 1;
                    final year = start.year + yearOffset;
                    final daysInMonth = DateTime(year, month + 1, 0).day;
                    final day = start.day.clamp(1, daysInMonth);
                    occurrences.add(
                      DateTime(year, month, day, start.hour, start.minute),
                    );
                  } else if (recurrence == 'A cada 2 meses') {
                    final targetMonth = start.month + (i * 2);
                    final yearOffset = (targetMonth - 1) ~/ 12;
                    final month = ((targetMonth - 1) % 12) + 1;
                    final year = start.year + yearOffset;
                    final daysInMonth = DateTime(year, month + 1, 0).day;
                    final day = start.day.clamp(1, daysInMonth);
                    occurrences.add(
                      DateTime(year, month, day, start.hour, start.minute),
                    );
                  }
                }
              }

              int recurrenceConflicts = 0;
              if (recurrence != 'Único') {
                for (final occ in occurrences) {
                  if (AvailabilityEngine.hasCollision(
                    start: occ,
                    end: occ.add(Duration(minutes: durationMinutes)),
                    existingAppointments: existingAppts,
                  )) {
                    recurrenceConflicts++;
                  }
                }
              }

              return AlertDialog(
                insetPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
                titlePadding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                actionsPadding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                actionsOverflowButtonSpacing: 4,
                title: const Row(
                  children: [
                    Icon(Icons.event, color: AppTheme.primaryBlue),
                    SizedBox(width: 8),
                    Expanded(child: Text('Novo Compromisso')),
                  ],
                ),
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SearchableDropdownFormField<String>(
                        isExpanded: true,
                        initialValue: appointmentCategory,
                        decoration: const InputDecoration(
                          labelText: 'Tipo de Compromisso',
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 'Bloco de Campo / Revisitas',
                            child: Text(
                              '⏱️ Bloco de Horário para Revisitas / Campo (ex: 3h)',
                            ),
                          ),
                          DropdownMenuItem(
                            value: 'Serviço de Campo',
                            child: Text('🚶 Saída de Campo / Testemunho'),
                          ),
                          DropdownMenuItem(
                            value: 'Revisita',
                            child: Text('🔄 Revisita'),
                          ),
                          DropdownMenuItem(
                            value: 'Estudo Bíblico',
                            child: Text('📖 Estudo Bíblico'),
                          ),
                          DropdownMenuItem(
                            value: 'Reunião',
                            child: Text('🏛️ Reunião Congregacional'),
                          ),
                          DropdownMenuItem(
                            value: 'Viagem',
                            child: Text('✈️ Viagem (Bloqueio de Agenda)'),
                          ),
                          DropdownMenuItem(
                            value: 'Folga',
                            child: Text(
                              '🏖️ Folga / Descanso (Bloqueio de Agenda)',
                            ),
                          ),
                          DropdownMenuItem(
                            value: 'Ausência',
                            child: Text('🚫 Ausência / Indisponível'),
                          ),
                          DropdownMenuItem(
                            value: 'Pessoal',
                            child: Text(
                              '👤 Pessoal (Médico, Família, Trabalho)',
                            ),
                          ),
                          DropdownMenuItem(
                            value: 'Outro',
                            child: Text('📌 Outro Compromisso'),
                          ),
                        ],
                        onChanged: (val) {
                          if (val != null) {
                            setDialogState(() {
                              appointmentCategory = val;
                              if (titleController.text.isEmpty) {
                                if (val == 'Pessoal') {
                                  titleController.text = 'Compromisso Pessoal';
                                }
                                if (val == 'Reunião') {
                                  titleController.text =
                                      'Reunião Congregacional';
                                }
                                if (val == 'Serviço de Campo') {
                                  titleController.text = 'Saída de Campo';
                                }
                                if (val == 'Bloco de Campo / Revisitas') {
                                  titleController.text =
                                      'Horário para Revisitas e Campo';
                                  durationMinutes = 180;
                                }
                                if (val == 'Viagem') {
                                  titleController.text = 'Viagem';
                                }
                                if (val == 'Folga') {
                                  titleController.text = 'Folga';
                                }
                                if (val == 'Ausência') {
                                  titleController.text = 'Ausência';
                                }
                              }
                            });
                          }
                        },
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: titleController,
                        decoration: InputDecoration(
                          labelText: 'Título do compromisso *',
                          hintText: appointmentCategory == 'Pessoal'
                              ? 'Ex: Consulta médica ou Banco'
                              : 'Ex: Revisita ou Estudo Bíblico',
                          suffixIcon: EmojiFieldButton(
                            controller: titleController,
                          ),
                        ),
                        autofocus: true,
                      ),
                      const SizedBox(height: 12),
                      if (people.isNotEmpty) ...[
                        SearchableDropdownFormField<String?>(
                          isExpanded: true,
                          initialValue: selectedPersonId,
                          decoration: const InputDecoration(
                            labelText: 'Contato Cadastrado (opcional)',
                            prefixIcon: Icon(Icons.person_outline, size: 20),
                          ),
                          items: [
                            const DropdownMenuItem<String?>(
                              value: null,
                              child: Text('Nenhum vínculo'),
                            ),
                            ...people.map(
                              (p) => DropdownMenuItem<String?>(
                                value: p.id,
                                child: Text(p.name),
                              ),
                            ),
                          ],
                          onChanged: (val) {
                            setDialogState(() {
                              selectedPersonId = val;
                              if (val != null) {
                                final p = people.firstWhere(
                                  (element) => element.id == val,
                                );
                                if (titleController.text.isEmpty ||
                                    titleController.text == 'Revisita' ||
                                    titleController.text == 'Estudo Bíblico') {
                                  titleController.text =
                                      '${appointmentCategory == "Estudo Bíblico" ? "Estudo" : "Revisita"}: ${p.name}';
                                }
                              }
                            });
                          },
                        ),
                        const SizedBox(height: 12),
                      ],
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            icon: const Icon(Icons.date_range, size: 16),
                            label: Text(AppDateUtils.formatDate(chosenDate)),
                            onPressed: () async {
                              final p = await showDatePicker(
                                context: context,
                                initialDate: chosenDate,
                                firstDate: DateTime.now().subtract(
                                  const Duration(days: 30),
                                ),
                                lastDate: DateTime.now().add(
                                  const Duration(days: 365),
                                ),
                              );
                              if (p != null) {
                                setDialogState(() => chosenDate = p);
                              }
                            },
                          ),
                          OutlinedButton.icon(
                            icon: const Icon(Icons.access_time, size: 16),
                            label: Text(
                              '${chosenTime.hour.toString().padLeft(2, '0')}:${chosenTime.minute.toString().padLeft(2, '0')}',
                            ),
                            onPressed: () async {
                              final t = await showTimePicker(
                                context: context,
                                initialTime: chosenTime,
                              );
                              if (t != null) {
                                setDialogState(() => chosenTime = t);
                              }
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      SearchableDropdownFormField<int>(
                        isExpanded: true,
                        initialValue: durationMinutes,
                        decoration: const InputDecoration(
                          labelText: 'Duração estimada',
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 15,
                            child: Text('15 min (Rápida)'),
                          ),
                          DropdownMenuItem(
                            value: 30,
                            child: Text('30 min (Padrão)'),
                          ),
                          DropdownMenuItem(value: 45, child: Text('45 min')),
                          DropdownMenuItem(
                            value: 60,
                            child: Text('60 min (1 hora)'),
                          ),
                          DropdownMenuItem(
                            value: 90,
                            child: Text('90 min (1h 30m)'),
                          ),
                          DropdownMenuItem(
                            value: 120,
                            child: Text('120 min (2 horas)'),
                          ),
                          DropdownMenuItem(
                            value: 180,
                            child: Text('180 min (3 horas — Bloco)'),
                          ),
                          DropdownMenuItem(
                            value: 240,
                            child: Text('240 min (4 horas — Bloco)'),
                          ),
                        ],
                        onChanged: (val) {
                          if (val != null) {
                            setDialogState(() => durationMinutes = val);
                          }
                        },
                      ),
                      const SizedBox(height: 12),
                      SearchableDropdownFormField<String>(
                        isExpanded: true,
                        initialValue: recurrence,
                        decoration: const InputDecoration(
                          labelText: 'Repetição / Recorrência',
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 'Único',
                            child: Text('Apenas esta data (Único)'),
                          ),
                          DropdownMenuItem(
                            value: '2x por semana',
                            child: Text('2x por semana'),
                          ),
                          DropdownMenuItem(
                            value: 'Semanal',
                            child: Text('Semanal (Toda semana)'),
                          ),
                          DropdownMenuItem(
                            value: 'Quinzenal',
                            child: Text('Quinzenal (A cada 15 dias)'),
                          ),
                          DropdownMenuItem(
                            value: 'Mensal',
                            child: Text('Mensal (a cada mês)'),
                          ),
                          DropdownMenuItem(
                            value: 'A cada 2 meses',
                            child: Text('A cada 2 meses (Bimestral)'),
                          ),
                        ],
                        onChanged: (val) {
                          if (val != null) {
                            setDialogState(() => recurrence = val);
                          }
                        },
                      ),
                      if (recurrence != 'Único') ...[
                        const SizedBox(height: 12),
                        SearchableDropdownFormField<int>(
                          isExpanded: true,
                          initialValue: recurrenceCount,
                          decoration: const InputDecoration(
                            labelText: 'Quantidade de ocorrências',
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: 4,
                              child: Text('4 ocorrências'),
                            ),
                            DropdownMenuItem(
                              value: 8,
                              child: Text('8 ocorrências'),
                            ),
                            DropdownMenuItem(
                              value: 12,
                              child: Text('12 ocorrências'),
                            ),
                            DropdownMenuItem(
                              value: 16,
                              child: Text('16 ocorrências'),
                            ),
                          ],
                          onChanged: (val) {
                            if (val != null) {
                              setDialogState(() => recurrenceCount = val);
                            }
                          },
                        ),
                        const SizedBox(height: 8),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text(
                            'Respeitar disponibilidade da agenda',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          subtitle: const Text(
                            'Pula automaticamente horários conflitantes via AvailabilityEngine',
                            style: TextStyle(fontSize: 11),
                          ),
                          value: respectAvailability,
                          onChanged: (val) =>
                              setDialogState(() => respectAvailability = val),
                        ),
                      ],
                      const SizedBox(height: 10),
                      TextField(
                        controller: locationController,
                        decoration: const InputDecoration(
                          labelText: 'Local ou observação',
                          hintText: 'Ex: Salão do Reino / Casa do estudante / Pessoal',
                        ),
                      ),
                      const SizedBox(height: 14),

                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color:
                              (recurrence == 'Único'
                                  ? availability.isAvailable
                                  : recurrenceConflicts == 0)
                              ? AppTheme.successGreen.withValues(alpha: 0.1)
                              : AppTheme.alertAmber.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color:
                                (recurrence == 'Único'
                                    ? availability.isAvailable
                                    : recurrenceConflicts == 0)
                                ? AppTheme.successGreen
                                : AppTheme.alertAmber,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  (recurrence == 'Único'
                                          ? availability.isAvailable
                                          : recurrenceConflicts == 0)
                                      ? Icons.check_circle
                                      : Icons.warning_amber,
                                  color:
                                      (recurrence == 'Único'
                                          ? availability.isAvailable
                                          : recurrenceConflicts == 0)
                                      ? AppTheme.successGreen
                                      : AppTheme.alertAmber,
                                  size: 20,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    recurrence == 'Único'
                                        ? availability.message
                                        : recurrenceConflicts == 0
                                        ? 'Todas as ${occurrences.length} datas estão 100% livres!'
                                        : 'Atenção: $recurrenceConflicts de ${occurrences.length} datas possuem sobreposição!',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                      color:
                                          (recurrence == 'Único'
                                              ? availability.isAvailable
                                              : recurrenceConflicts == 0)
                                          ? AppTheme.successGreen
                                          : const Color(0xFF92400E),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (recurrence == 'Único' &&
                                !availability.isAvailable &&
                                availability
                                    .suggestedAlternativeSlots
                                    .isNotEmpty) ...[
                              const SizedBox(height: 6),
                              const Text(
                                'Sugestões livres:',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              Wrap(
                                spacing: 6,
                                children: availability.suggestedAlternativeSlots
                                    .map((s) {
                                      return ActionChip(
                                        label: Text(AppDateUtils.formatTime(s)),
                                        onPressed: () {
                                          setDialogState(() {
                                            chosenDate = s;
                                            chosenTime = TimeOfDay.fromDateTime(
                                              s,
                                            );
                                          });
                                        },
                                      );
                                    })
                                    .toList(),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Cancelar'),
                  ),
                  ElevatedButton(
                    onPressed: () async {
                      final title = titleController.text.trim();
                      if (title.isEmpty) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Informe o título do compromisso.'),
                          ),
                        );
                        return;
                      }

                      final repo = ref.read(repositoryProvider);
                      int createdCount = 0;
                      int skippedCount = 0;
                      final runningAppts = List<AppointmentEntry>.from(
                        existingAppts,
                      );
                      final String
                      blockCategory = switch (appointmentCategory) {
                        'Reunião' =>
                          MinistrySchedulePolicy.categoryCongregationMeeting,
                        'Viagem' ||
                        'Folga' ||
                        'Ausência' ||
                        'Pessoal' ||
                        'Outro' => MinistrySchedulePolicy.categoryNonMinistry,
                        'Revisita' =>
                          MinistrySchedulePolicy.categoryRevisitaSlot,
                        'Estudo Bíblico' =>
                          MinistrySchedulePolicy.categoryStudySlot,
                        'Serviço de Campo' || 'Bloco de Campo / Revisitas' =>
                          MinistrySchedulePolicy.categoryMinistryBlock,
                        _ => MinistrySchedulePolicy.categoryActivitySlot,
                      };
                      final String? seriesId = occurrences.length > 1
                          ? const Uuid().v4()
                          : null;

                      for (final occ in occurrences) {
                        final occEnd = occ.add(
                          Duration(minutes: durationMinutes),
                        );
                        final hasConflict = AvailabilityEngine.hasCollision(
                          start: occ,
                          end: occEnd,
                          existingAppointments: runningAppts,
                        );

                        if (hasConflict &&
                            respectAvailability &&
                            occurrences.length > 1) {
                          skippedCount++;
                          continue;
                        }

                        final newEntry = await repo.createAppointment(
                          personId: selectedPersonId,
                          title: title,
                          startTime: occ,
                          endTime: occEnd,
                          durationMinutes: durationMinutes,
                          status: 'confirmado',
                          locationNotes: locationController.text.trim().isEmpty
                              ? null
                              : locationController.text.trim(),
                          recurrenceSeriesId: seriesId,
                          recurrenceRule: occurrences.length > 1
                              ? recurrence
                              : null,
                          blockCategory: blockCategory,
                        );
                        runningAppts.add(newEntry);
                        createdCount++;
                      }

                      if (ctx.mounted) Navigator.pop(ctx);
                      if (context.mounted) {
                        final message = occurrences.length == 1
                            ? 'Compromisso agendado no calendário com sucesso!'
                            : '$createdCount compromisso(s) recorrente(s) agendado(s)!${skippedCount > 0 ? " ($skippedCount pulado(s) por conflito)" : ""}';
                        ScaffoldMessenger.of(context)
                            .showSnackBar(SnackBar(content: Text(message)));
                      }
                    },
                    child: const Text('Salvar no Calendário'),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  void _showAppointmentActions(BuildContext context, AppointmentEntry appt) {
    if (appt.id.startsWith('task:')) {
      final taskId = appt.id.replaceFirst('task:', '');
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(appt.title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Data Limite: ${AppDateUtils.formatDate(appt.startTime)}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              if (appt.locationNotes != null) ...[
                const SizedBox(height: 8),
                Text(appt.locationNotes!),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Fechar'),
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.check_circle_outline),
              label: const Text('Concluir'),
              onPressed: () async {
                Navigator.pop(ctx);
                await ref
                    .read(taskManagerProvider)
                    .toggleTaskComplete(taskId, completed: true);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Tarefa marcada como concluída!'),
                    ),
                  );
                }
              },
            ),
            FilledButton.icon(
              icon: const Icon(Icons.open_in_new),
              label: const Text('Ver Tarefas'),
              onPressed: () {
                Navigator.pop(ctx);
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const TasksScreen()),
                );
              },
            ),
          ],
        ),
      );
      return;
    }
    if (appt.id.startsWith('project:')) {
      final projectId = appt.id.replaceFirst('project:', '');
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(appt.title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Prazo do Projeto: ${AppDateUtils.formatDate(appt.startTime)}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              if (appt.locationNotes != null) ...[
                const SizedBox(height: 8),
                Text(appt.locationNotes!),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Fechar'),
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.check_circle_outline),
              label: const Text('Concluir'),
              onPressed: () async {
                Navigator.pop(ctx);
                await ref
                    .read(projectManagerProvider)
                    .updateProjectStatus(projectId, 'completed');
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Projeto marcado como concluído!'),
                    ),
                  );
                }
              },
            ),
            FilledButton.icon(
              icon: const Icon(Icons.folder_open),
              label: const Text('Abrir Projeto'),
              onPressed: () {
                Navigator.pop(ctx);
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ProjectDetailScreen(projectId: projectId),
                  ),
                );
              },
            ),
          ],
        ),
      );
      return;
    }
    if (appt.id.startsWith('external-calendar:')) {
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(appt.title),
          content: Text(
            'Evento sincronizado de calendário externo.\n'
            '${AppDateUtils.formatDateTime(appt.startTime)} — '
            '${AppDateUtils.formatDateTime(appt.endTime)}'
            '${appt.locationNotes == null ? "" : "\n${appt.locationNotes}"}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Fechar'),
            ),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.alertRed,
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.delete_outline, size: 18),
              label: const Text('Excluir / Remover'),
              onPressed: () async {
                Navigator.pop(ctx);
                await _deleteExternalCalendarAppointment(appt);
              },
            ),
          ],
        ),
      );
      return;
    }
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.85,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      backgroundColor: _AppointmentsScreenState._getStatusColor(
                        appt.status,
                      ).withValues(alpha: 0.15),
                      child: Icon(
                        Icons.event,
                        color: _AppointmentsScreenState._getStatusColor(
                          appt.status,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            appt.title,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            '${AppDateUtils.formatDateTime(appt.startTime)} - ${AppDateUtils.formatTime(appt.endTime)} (${appt.durationMinutes} min)',
                            style: const TextStyle(
                              color: AppTheme.textMuted,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const Divider(height: 24),
                if (MinistrySchedulePolicy.canHoldFittedActivities(appt))
                  ListTile(
                    leading: const Icon(
                      Icons.playlist_add,
                      color: AppTheme.primaryBlue,
                    ),
                    title: const Text(
                      'Encaixar Revisitas / Estudos / Atividades',
                    ),
                    subtitle: const Text(
                      'Adicione pessoas e modalidades dentro do tempo reservado',
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      _showBlockFittingModal(context, appt);
                    },
                  ),
                ListTile(
                  leading: const Icon(
                    Icons.edit_outlined,
                    color: AppTheme.primaryBlue,
                  ),
                  title: const Text('Editar Compromisso / Série'),
                  subtitle: const Text(
                    'Altera título, horário, categoria (apenas hoje ou série)',
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _showEditAppointmentModal(context, appt);
                  },
                ),
                ListTile(
                  leading: const Icon(
                    Icons.sync_alt,
                    color: AppTheme.primaryBlue,
                  ),
                  title: const Text('Reagendar (Preservar Histórico)'),
                  subtitle: const Text(
                    'Move para nova data mantendo rastreabilidade',
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _showRescheduleModal(context, appt);
                  },
                ),
                ListTile(
                  leading: const Icon(
                    Icons.check_circle_outline,
                    color: AppTheme.successGreen,
                  ),
                  title: const Text('Marcar como Realizado'),
                  onTap: () async {
                    final repo = ref.read(repositoryProvider);
                    await repo.updateAppointment(
                      appt.copyWith(status: 'realizado'),
                    );
                    if (ctx.mounted) Navigator.pop(ctx);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.alt_route, color: Colors.orange),
                  title: const Text('Estudante Desmarcou (Ver Plano B)'),
                  subtitle: const Text(
                    'Marca como cancelado e sugere contatos próximos para o horário',
                  ),
                  onTap: () async {
                    Navigator.pop(ctx);
                    final repo = ref.read(repositoryProvider);
                    await repo.updateAppointment(
                      appt.copyWith(status: 'cancelado'),
                    );

                    final people = ref.read(peopleStreamProvider).value ?? [];
                    final visits = ref.read(visitsStreamProvider).value ?? [];
                    final cancelledPerson = appt.personId != null
                        ? people.where((p) => p.id == appt.personId).firstOrNull
                        : null;

                    final targetPerson =
                        cancelledPerson ??
                        PersonEntry(
                          id: 'temp_appt_${appt.id}',
                          name: appt.title,
                          status: 'potencial',
                          tags: '[]',
                          firstContactAt: DateTime.now(),
                          createdAt: DateTime.now(),
                          updatedAt: DateTime.now(),
                          revision: 1,
                        );

                    final suggestions = PlanBRecommender.getSuggestions(
                      cancelledPerson: targetPerson,
                      allPeople: people,
                      allVisits: visits,
                      currentLat: targetPerson.latitude,
                      currentLng: targetPerson.longitude,
                      targetDateTime: appt.startTime,
                    );

                    if (context.mounted) {
                      PlanBDialog.show(
                        context,
                        cancelledPerson: targetPerson,
                        suggestions: suggestions,
                      );
                    }
                  },
                ),
                if (appt.personId != null)
                  ListTile(
                    leading: const Icon(
                      Icons.person_outline,
                      color: AppTheme.accentTeal,
                    ),
                    title: const Text('Abrir Cadastro da Pessoa'),
                    onTap: () {
                      Navigator.pop(ctx);
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) =>
                              PersonDetailScreen(personId: appt.personId!),
                        ),
                      );
                    },
                  ),
                ListTile(
                  leading: const Icon(
                    Icons.calendar_month,
                    color: Color(0xFF1E40AF),
                  ),
                  title: const Text('Adicionar ao Google Agenda'),
                  subtitle: const Text(
                    'Abre o Google Agenda no navegador com dados preenchidos',
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _exportToGoogleCalendar(appt);
                  },
                ),
                ListTile(
                  leading: const Icon(
                    Icons.delete_outline,
                    color: AppTheme.alertRed,
                  ),
                  title: const Text(
                    'Excluir Compromisso',
                    style: TextStyle(color: AppTheme.alertRed),
                  ),
                  onTap: () async {
                    Navigator.pop(ctx);
                    await _confirmAndDeleteAppointment(context, appt);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showRescheduleModal(BuildContext context, AppointmentEntry appt) {
    DateTime chosenDate = appt.startTime.add(const Duration(days: 7));
    TimeOfDay chosenTime = TimeOfDay.fromDateTime(appt.startTime);
    int durationMinutes = appt.durationMinutes;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final start = DateTime(
            chosenDate.year,
            chosenDate.month,
            chosenDate.day,
            chosenTime.hour,
            chosenTime.minute,
          );
          final existingAppts =
              ref.read(appointmentsStreamProvider).value ?? [];
          final availability = AvailabilityEngine.checkAvailability(
            startTime: start,
            durationMinutes: durationMinutes,
            existingAppointments: existingAppts,
            excludeAppointmentId: appt.id,
          );

          return AlertDialog(
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 16,
            ),
            titlePadding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            actionsPadding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            actionsOverflowButtonSpacing: 4,
            title: const Row(
              children: [
                Icon(Icons.sync_alt, color: AppTheme.primaryBlue),
                SizedBox(width: 8),
                Text('Reagendar Compromisso'),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    appt.title,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Anterior: ${AppDateUtils.formatDateTime(appt.startTime)}',
                    style: const TextStyle(
                      color: AppTheme.textMuted,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      OutlinedButton.icon(
                        icon: const Icon(Icons.date_range, size: 16),
                        label: Text(AppDateUtils.formatDate(chosenDate)),
                        onPressed: () async {
                          final p = await showDatePicker(
                            context: context,
                            initialDate: chosenDate,
                            firstDate: DateTime.now().subtract(
                              const Duration(days: 30),
                            ),
                            lastDate: DateTime.now().add(
                              const Duration(days: 365),
                            ),
                          );
                          if (p != null) setDialogState(() => chosenDate = p);
                        },
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.access_time, size: 16),
                        label: Text(
                          '${chosenTime.hour.toString().padLeft(2, '0')}:${chosenTime.minute.toString().padLeft(2, '0')}',
                        ),
                        onPressed: () async {
                          final t = await showTimePicker(
                            context: context,
                            initialTime: chosenTime,
                          );
                          if (t != null) setDialogState(() => chosenTime = t);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: availability.isAvailable
                          ? AppTheme.successGreen.withValues(alpha: 0.1)
                          : AppTheme.alertAmber.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: availability.isAvailable
                            ? AppTheme.successGreen
                            : AppTheme.alertAmber,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              availability.isAvailable
                                  ? Icons.check_circle
                                  : Icons.warning_amber,
                              color: availability.isAvailable
                                  ? AppTheme.successGreen
                                  : AppTheme.alertAmber,
                              size: 18,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                availability.message,
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                  color: availability.isAvailable
                                      ? AppTheme.successGreen
                                      : const Color(0xFF92400E),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancelar'),
              ),
              ElevatedButton(
                onPressed: () async {
                  final repo = ref.read(repositoryProvider);
                  await repo.rescheduleAppointment(
                    oldAppointment: appt,
                    newStartTime: start,
                    newEndTime: start.add(Duration(minutes: durationMinutes)),
                  );
                  if (ctx.mounted) Navigator.pop(ctx);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Compromisso reagendado com sucesso! Histórico preservado.',
                        ),
                      ),
                    );
                  }
                },
                child: const Text('Confirmar Reagendamento'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showFieldMinistryScheduleModal(BuildContext context) {
    DateTime chosenDate = _selectedDate;
    TimeOfDay chosenTime = const TimeOfDay(hour: 9, minute: 0);
    int durationMinutes = 120; // 2 horas padrão
    String modality = 'De Casa em Casa';
    String recurrence = 'Toda semana';
    int recurrenceCount = 8;
    bool respectAvailability = true;

    showDialog(
      context: context,
      builder: (ctx) => ManagedTextControllers(
        initialTexts: const [''],
        builder: (ctx, ctrls) {
          final locationController = ctrls[0];

          return StatefulBuilder(
            builder: (ctx, setDialogState) {
              final start = DateTime(
                chosenDate.year,
                chosenDate.month,
                chosenDate.day,
                chosenTime.hour,
                chosenTime.minute,
              );
              final existingAppts =
                  ref.read(appointmentsStreamProvider).value ?? [];
              final availability = AvailabilityEngine.checkAvailability(
                startTime: start,
                durationMinutes: durationMinutes,
                existingAppointments: existingAppts,
              );

              final occurrences = <DateTime>[start];
              if (recurrence != 'Único') {
                for (int i = 1; i < recurrenceCount; i++) {
                  if (recurrence == 'Toda semana') {
                    occurrences.add(start.add(Duration(days: i * 7)));
                  } else if (recurrence == 'A cada 15 dias') {
                    occurrences.add(start.add(Duration(days: i * 14)));
                  } else if (recurrence == 'Mensal') {
                    final targetMonth = start.month + i;
                    final yearOffset = (targetMonth - 1) ~/ 12;
                    final month = ((targetMonth - 1) % 12) + 1;
                    final year = start.year + yearOffset;
                    final daysInMonth = DateTime(year, month + 1, 0).day;
                    final day = start.day.clamp(1, daysInMonth);
                    occurrences.add(
                      DateTime(year, month, day, start.hour, start.minute),
                    );
                  }
                }
              }

              return AlertDialog(
                insetPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
                titlePadding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                actionsPadding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                actionsOverflowButtonSpacing: 4,
                title: const Row(
                  children: [
                    Icon(Icons.alarm_add, color: AppTheme.primaryBlue),
                    SizedBox(width: 8),
                    Expanded(child: Text('Programar Serviço de Campo')),
                  ],
                ),
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SearchableDropdownFormField<String>(
                        isExpanded: true,
                        initialValue: modality,
                        decoration: const InputDecoration(
                          labelText: 'Modalidade de Testemunho',
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 'De Casa em Casa',
                            child: Text('🏠 De Casa em Casa'),
                          ),
                          DropdownMenuItem(
                            value: 'Testemunho Público (Carrinho)',
                            child: Text('🛒 Testemunho Público (Carrinho)'),
                          ),
                          DropdownMenuItem(
                            value: 'Testemunho Informal',
                            child: Text('💬 Testemunho Informal'),
                          ),
                          DropdownMenuItem(
                            value: 'Cartas e Telefone',
                            child: Text('✉️ Cartas e Telefone'),
                          ),
                          DropdownMenuItem(
                            value: 'Outro',
                            child: Text('📌 Outro'),
                          ),
                        ],
                        onChanged: (val) {
                          if (val != null) setDialogState(() => modality = val);
                        },
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            icon: const Icon(Icons.date_range, size: 16),
                            label: Text(AppDateUtils.formatDate(chosenDate)),
                            onPressed: () async {
                              final p = await showDatePicker(
                                context: context,
                                initialDate: chosenDate,
                                firstDate: DateTime.now().subtract(
                                  const Duration(days: 30),
                                ),
                                lastDate: DateTime.now().add(
                                  const Duration(days: 365),
                                ),
                              );
                              if (p != null) {
                                setDialogState(() => chosenDate = p);
                              }
                            },
                          ),
                          OutlinedButton.icon(
                            icon: const Icon(Icons.access_time, size: 16),
                            label: Text(
                              '${chosenTime.hour.toString().padLeft(2, '0')}:${chosenTime.minute.toString().padLeft(2, '0')}',
                            ),
                            onPressed: () async {
                              final t = await showTimePicker(
                                context: context,
                                initialTime: chosenTime,
                              );
                              if (t != null) {
                                setDialogState(() => chosenTime = t);
                              }
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      SearchableDropdownFormField<int>(
                        isExpanded: true,
                        initialValue: durationMinutes,
                        decoration: const InputDecoration(
                          labelText: 'Duração Prevista',
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 60,
                            child: Text('1 hora (60 min)'),
                          ),
                          DropdownMenuItem(
                            value: 90,
                            child: Text('1h 30m (90 min)'),
                          ),
                          DropdownMenuItem(
                            value: 120,
                            child: Text('2 horas (120 min)'),
                          ),
                          DropdownMenuItem(
                            value: 150,
                            child: Text('2h 30m (150 min)'),
                          ),
                          DropdownMenuItem(
                            value: 180,
                            child: Text('3 horas (180 min — Bloco)'),
                          ),
                          DropdownMenuItem(
                            value: 240,
                            child: Text('4 horas (240 min — Bloco)'),
                          ),
                          DropdownMenuItem(
                            value: 300,
                            child: Text('5 horas (300 min — Bloco)'),
                          ),
                          DropdownMenuItem(
                            value: 360,
                            child: Text('6 horas (360 min — Bloco)'),
                          ),
                        ],
                        onChanged: (val) {
                          if (val != null) {
                            setDialogState(() => durationMinutes = val);
                          }
                        },
                      ),
                      const SizedBox(height: 12),
                      SearchableDropdownFormField<String>(
                        isExpanded: true,
                        initialValue: recurrence,
                        decoration: const InputDecoration(
                          labelText: 'Repetição / Recorrência',
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 'Único',
                            child: Text('Apenas esta data (Único)'),
                          ),
                          DropdownMenuItem(
                            value: 'Toda semana',
                            child: Text('Toda semana (Semanal)'),
                          ),
                          DropdownMenuItem(
                            value: 'A cada 15 dias',
                            child: Text('A cada 15 dias (Quinzenal)'),
                          ),
                          DropdownMenuItem(
                            value: 'Mensal',
                            child: Text('Mensal (a cada 4 semanas)'),
                          ),
                        ],
                        onChanged: (val) {
                          if (val != null) {
                            setDialogState(() => recurrence = val);
                          }
                        },
                      ),
                      if (recurrence != 'Único') ...[
                        const SizedBox(height: 12),
                        SearchableDropdownFormField<int>(
                          isExpanded: true,
                          initialValue: recurrenceCount,
                          decoration: const InputDecoration(
                            labelText: 'Quantidade de ocorrências',
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: 4,
                              child: Text('4 semanas (1 mês)'),
                            ),
                            DropdownMenuItem(
                              value: 8,
                              child: Text('8 semanas (2 meses)'),
                            ),
                            DropdownMenuItem(
                              value: 12,
                              child: Text('12 semanas (3 meses)'),
                            ),
                            DropdownMenuItem(
                              value: 16,
                              child: Text('16 semanas (4 meses)'),
                            ),
                          ],
                          onChanged: (val) {
                            if (val != null) {
                              setDialogState(() => recurrenceCount = val);
                            }
                          },
                        ),
                        const SizedBox(height: 8),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text(
                            'Respeitar disponibilidade da agenda',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          subtitle: const Text(
                            'Pula automaticamente horários conflitantes via AvailabilityEngine',
                            style: TextStyle(fontSize: 11),
                          ),
                          value: respectAvailability,
                          onChanged: (val) =>
                              setDialogState(() => respectAvailability = val),
                        ),
                      ],
                      const SizedBox(height: 10),
                      TextField(
                        controller: locationController,
                        decoration: const InputDecoration(
                          labelText: 'Ponto de Encontro / Território',
                          hintText:
                              'Ex: Salão do Reino / Praça Central / Setor 03',
                        ),
                      ),
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: availability.isAvailable
                              ? AppTheme.successGreen.withValues(alpha: 0.1)
                              : AppTheme.alertAmber.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: availability.isAvailable
                                ? AppTheme.successGreen
                                : AppTheme.alertAmber,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              availability.isAvailable
                                  ? Icons.check_circle
                                  : Icons.warning_amber,
                              color: availability.isAvailable
                                  ? AppTheme.successGreen
                                  : AppTheme.alertAmber,
                              size: 20,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                availability.message,
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                  color: availability.isAvailable
                                      ? AppTheme.successGreen
                                      : const Color(0xFF92400E),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Cancelar'),
                  ),
                  ElevatedButton(
                    onPressed: () async {
                      final repo = ref.read(repositoryProvider);
                      int createdCount = 0;
                      int skippedCount = 0;
                      final runningAppts = List<AppointmentEntry>.from(
                        existingAppts,
                      );
                      final String? seriesId = occurrences.length > 1
                          ? const Uuid().v4()
                          : null;

                      for (final occ in occurrences) {
                        final occEnd = occ.add(
                          Duration(minutes: durationMinutes),
                        );
                        final hasConflict = AvailabilityEngine.hasCollision(
                          start: occ,
                          end: occEnd,
                          existingAppointments: runningAppts,
                        );

                        if (hasConflict &&
                            respectAvailability &&
                            occurrences.length > 1) {
                          skippedCount++;
                          continue;
                        }

                        final newEntry = await repo.createAppointment(
                          title: 'Saída de Campo ($modality)',
                          startTime: occ,
                          endTime: occEnd,
                          durationMinutes: durationMinutes,
                          status: 'confirmado',
                          locationNotes: locationController.text.trim().isEmpty
                              ? null
                              : locationController.text.trim(),
                          recurrenceSeriesId: seriesId,
                          recurrenceRule: occurrences.length > 1
                              ? recurrence
                              : null,
                          blockCategory:
                              MinistrySchedulePolicy.categoryMinistryBlock,
                        );
                        runningAppts.add(newEntry);
                        createdCount++;
                      }

                      if (ctx.mounted) Navigator.pop(ctx);
                      if (context.mounted) {
                        final message = occurrences.length == 1
                            ? 'Saída de campo programada com sucesso!'
                            : '$createdCount saídas de campo programadas!${skippedCount > 0 ? " ($skippedCount puladas por conflito)" : ""}';
                        ScaffoldMessenger.of(context)
                            .showSnackBar(SnackBar(content: Text(message)));
                      }
                    },
                    child: const Text('Programar Saída'),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  Future<void> _cancelAndShowPlanB(
    BuildContext context,
    AppointmentEntry appt,
  ) async {
    final repo = ref.read(repositoryProvider);
    await repo.updateAppointment(appt.copyWith(status: 'cancelado'));

    final people = ref.read(peopleStreamProvider).value ?? [];
    final visits = ref.read(visitsStreamProvider).value ?? [];
    final cancelledPerson = appt.personId != null
        ? people.where((p) => p.id == appt.personId).firstOrNull
        : null;

    final targetPerson =
        cancelledPerson ??
        PersonEntry(
          id: 'temp_appt_${appt.id}',
          name: appt.title,
          status: 'potencial',
          tags: '[]',
          firstContactAt: DateTime.now(),
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
          revision: 1,
        );

    final suggestions = PlanBRecommender.getSuggestions(
      cancelledPerson: targetPerson,
      allPeople: people,
      allVisits: visits,
      currentLat: targetPerson.latitude,
      currentLng: targetPerson.longitude,
      targetDateTime: appt.startTime,
    );

    if (context.mounted) {
      PlanBDialog.show(
        context,
        cancelledPerson: targetPerson,
        suggestions: suggestions,
      );
    }
  }

  Future<RecurrenceEditScope?> _pickRecurrenceScope(
    BuildContext context, {
    required AppointmentEntry anchor,
    required int totalCount,
    required String actionLabel,
  }) {
    return showDialog<RecurrenceEditScope>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(actionLabel),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Este agendamento faz parte de uma série com $totalCount ocorrências.',
              style: const TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 12),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.today),
              title: Text(
                'Somente este dia (${AppDateUtils.formatDate(anchor.startTime)})',
              ),
              onTap: () => Navigator.pop(ctx, RecurrenceEditScope.onlyThis),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.arrow_forward),
              title: const Text('Este e os próximos (para frente)'),
              onTap: () =>
                  Navigator.pop(ctx, RecurrenceEditScope.thisAndFuture),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.arrow_back),
              title: const Text('Este e os anteriores (retroativo para trás)'),
              onTap: () =>
                  Navigator.pop(ctx, RecurrenceEditScope.thisAndPrevious),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.all_inclusive),
              title: Text('Toda a série ($totalCount ocorrências)'),
              onTap: () => Navigator.pop(ctx, RecurrenceEditScope.allInSeries),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
        ],
      ),
    );
  }

  Future<void> _deleteExternalCalendarAppointment(AppointmentEntry appt) async {
    final coord = ref.read(calendarSyncCoordinatorProvider);
    final db = ref.read(databaseProvider);
    final rowId = appt.id.replaceFirst('external-calendar:', '');
    final extRow = await (db.select(
      db.externalCalendarEvents,
    )..where((t) => t.id.equals(rowId))).getSingleOrNull();

    String feedback;
    if (extRow != null && extRow.provider == 'apple_eventkit') {
      final ok = await coord.appleProvider.deleteExternalEvent(
        db,
        extRow.externalEventId,
      );
      if (!ok) {
        final now = DateTime.now();
        await (db.update(
          db.externalCalendarEvents,
        )..where((t) => t.id.equals(extRow.id))).write(
          ExternalCalendarEventsCompanion(
            isDeletedExternal: const Value(true),
            deletedAt: Value(now),
            updatedAt: Value(now),
            revision: Value(extRow.revision + 1),
          ),
        );
      }
      feedback = ok
          ? 'Evento excluído do Apple Calendário e da Agenda.'
          : 'Evento ocultado da sua Agenda.';
    } else {
      final res = await coord.googleProvider.deleteExternalEventDetailed(
        db,
        appt.id,
      );
      feedback =
          res.message ??
          (res.removed
              ? 'Evento removido da Agenda.'
              : 'Não foi possível remover o evento externo.');
    }

    if (_selectedAppointmentId == appt.id) {
      _updateState(() => _selectedAppointmentId = null);
    }
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(feedback)));
    }
  }

  Future<void> _confirmAndDeleteAppointment(
    BuildContext context,
    AppointmentEntry appt,
  ) async {
    if (appt.id.startsWith('external-calendar:')) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Excluir Evento Externo?'),
          content: Text(
            'Deseja remover "${appt.title}" do calendário conectado e da Agenda?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppTheme.alertRed),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Excluir'),
            ),
          ],
        ),
      );
      if (confirm == true) {
        await _deleteExternalCalendarAppointment(appt);
      }
      return;
    }

    final messenger = ScaffoldMessenger.of(context);
    final repo = ref.read(repositoryProvider);
    final allAppts = ref.read(appointmentsStreamProvider).value ?? [];
    final siblings = MinistrySchedulePolicy.findSeriesSiblings(allAppts, appt);
    if (siblings.length > 1) {
      final scope = await _pickRecurrenceScope(
        context,
        anchor: appt,
        totalCount: siblings.length,
        actionLabel: 'Excluir Agendamento Recorrente',
      );
      if (scope == null) return;
      final targets = MinistrySchedulePolicy.filterByScope(
        siblings,
        appt,
        scope,
      );
      await repo.deleteAppointmentSeries(targets);
      if (_selectedAppointmentId == appt.id) {
        _updateState(() => _selectedAppointmentId = null);
      }
      if (messenger.mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              '${targets.length} agendamento(s) excluído(s) da série.',
            ),
          ),
        );
      }
      return;
    }

    await repo.deleteAppointment(appt.id);
    if (_selectedAppointmentId == appt.id) {
      _updateState(() => _selectedAppointmentId = null);
    }
    if (messenger.mounted) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Compromisso movido para a lixeira.')),
      );
    }
  }

  void _showEditAppointmentModal(BuildContext context, AppointmentEntry appt) {
    DateTime chosenDate = appt.startTime;
    TimeOfDay chosenTime = TimeOfDay.fromDateTime(appt.startTime);
    int durationMinutes = appt.durationMinutes > 0 ? appt.durationMinutes : 60;
    String selectedCategory =
        appt.blockCategory ??
        (MinistrySchedulePolicy.isOfficialBanner(appt)
            ? MinistrySchedulePolicy.categoryOfficialBanner
            : MinistrySchedulePolicy.categoryMinistryBlock);

    showDialog<void>(
      context: context,
      builder: (ctx) => ManagedTextControllers(
        initialTexts: [appt.title, appt.locationNotes ?? ''],
        builder: (ctx, ctrls) {
          final titleCtrl = ctrls[0];
          final notesCtrl = ctrls[1];
          return StatefulBuilder(
            builder: (ctx, setDlgState) => AlertDialog(
              title: const Row(
                children: [
                  Icon(
                    Icons.edit_calendar_outlined,
                    color: AppTheme.primaryBlue,
                  ),
                  SizedBox(width: 8),
                  Expanded(child: Text('Editar Compromisso / Série')),
                ],
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: titleCtrl,
                      decoration: const InputDecoration(labelText: 'Título *'),
                    ),
                    const SizedBox(height: 12),
                    SearchableDropdownFormField<String>(
                      isExpanded: true,
                      initialValue: selectedCategory,
                      decoration: const InputDecoration(
                        labelText: 'Categoria / Contabilização',
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: MinistrySchedulePolicy.categoryMinistryBlock,
                          child: Text(
                            'Bloco de Campo / Revisitas (conta horas)',
                          ),
                        ),
                        DropdownMenuItem(
                          value: MinistrySchedulePolicy.categoryRevisitaSlot,
                          child: Text('Revisita'),
                        ),
                        DropdownMenuItem(
                          value: MinistrySchedulePolicy.categoryStudySlot,
                          child: Text('Estudo Bíblico'),
                        ),
                        DropdownMenuItem(
                          value: MinistrySchedulePolicy.categoryActivitySlot,
                          child: Text('Atividade Ministerial'),
                        ),
                        DropdownMenuItem(
                          value: MinistrySchedulePolicy
                              .categoryCongregationMeeting,
                          child: Text(
                            'Reunião Congregacional (não soma horas)',
                          ),
                        ),
                        DropdownMenuItem(
                          value: MinistrySchedulePolicy.categoryNonMinistry,
                          child: Text('Pessoal / Ausência (não soma horas)'),
                        ),
                        DropdownMenuItem(
                          value: MinistrySchedulePolicy.categoryOfficialBanner,
                          child: Text('Evento Teocrático (Faixa Multi-dia)'),
                        ),
                      ],
                      onChanged: (v) {
                        if (v != null) {
                          setDlgState(() => selectedCategory = v);
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          icon: const Icon(Icons.date_range, size: 16),
                          label: Text(AppDateUtils.formatDate(chosenDate)),
                          onPressed: () async {
                            final d = await showDatePicker(
                              context: ctx,
                              initialDate: chosenDate,
                              firstDate: DateTime(2020),
                              lastDate: DateTime.now().add(
                                const Duration(days: 730),
                              ),
                            );
                            if (d != null) {
                              setDlgState(() => chosenDate = d);
                            }
                          },
                        ),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.access_time, size: 16),
                          label: Text(
                            '${chosenTime.hour.toString().padLeft(2, '0')}:${chosenTime.minute.toString().padLeft(2, '0')}',
                          ),
                          onPressed: () async {
                            final t = await showTimePicker(
                              context: ctx,
                              initialTime: chosenTime,
                            );
                            if (t != null) {
                              setDlgState(() => chosenTime = t);
                            }
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SearchableDropdownFormField<int>(
                      isExpanded: true,
                      initialValue:
                          const [
                            15,
                            30,
                            45,
                            60,
                            90,
                            120,
                            150,
                            180,
                            240,
                            300,
                            360,
                          ].contains(durationMinutes)
                          ? durationMinutes
                          : 60,
                      decoration: const InputDecoration(labelText: 'Duração'),
                      items: const [
                        DropdownMenuItem(value: 15, child: Text('15 min')),
                        DropdownMenuItem(value: 30, child: Text('30 min')),
                        DropdownMenuItem(value: 45, child: Text('45 min')),
                        DropdownMenuItem(value: 60, child: Text('1 hora')),
                        DropdownMenuItem(value: 90, child: Text('1h 30m')),
                        DropdownMenuItem(value: 120, child: Text('2 horas')),
                        DropdownMenuItem(value: 150, child: Text('2h 30m')),
                        DropdownMenuItem(value: 180, child: Text('3 horas')),
                        DropdownMenuItem(value: 240, child: Text('4 horas')),
                        DropdownMenuItem(value: 300, child: Text('5 horas')),
                        DropdownMenuItem(value: 360, child: Text('6 horas')),
                      ],
                      onChanged: (v) {
                        if (v != null) setDlgState(() => durationMinutes = v);
                      },
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: notesCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Local / Observações',
                      ),
                      maxLines: 2,
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancelar'),
                ),
                ElevatedButton(
                  onPressed: () async {
                    final cleanTitle = titleCtrl.text.trim();
                    if (cleanTitle.isEmpty) return;
                    final cleanNotes = notesCtrl.text.trim().isEmpty
                        ? null
                        : notesCtrl.text.trim();
                    final newStart = DateTime(
                      chosenDate.year,
                      chosenDate.month,
                      chosenDate.day,
                      chosenTime.hour,
                      chosenTime.minute,
                    );
                    final newEnd = newStart.add(
                      Duration(minutes: durationMinutes),
                    );
                    final messenger = ScaffoldMessenger.of(context);
                    final nav = Navigator.of(ctx);
                    final repo = ref.read(repositoryProvider);
                    final allAppts =
                        ref.read(appointmentsStreamProvider).value ?? [];
                    final siblings = MinistrySchedulePolicy.findSeriesSiblings(
                      allAppts,
                      appt,
                    );

                    var scope = RecurrenceEditScope.onlyThis;
                    if (siblings.length > 1) {
                      final pickedScope = await _pickRecurrenceScope(
                        ctx,
                        anchor: appt,
                        totalCount: siblings.length,
                        actionLabel: 'Aplicar alteração na série',
                      );
                      if (pickedScope == null) return;
                      scope = pickedScope;
                    }

                    if (scope == RecurrenceEditScope.onlyThis ||
                        siblings.length <= 1) {
                      await repo.updateAppointment(
                        appt.copyWith(
                          title: cleanTitle,
                          startTime: newStart,
                          endTime: newEnd,
                          durationMinutes: durationMinutes,
                          locationNotes: Value(cleanNotes),
                          blockCategory: Value(selectedCategory),
                        ),
                      );
                    } else {
                      final targets = MinistrySchedulePolicy.filterByScope(
                        siblings,
                        appt,
                        scope,
                      );
                      final oldTod =
                          appt.startTime.hour * 60 + appt.startTime.minute;
                      final newTod = chosenTime.hour * 60 + chosenTime.minute;
                      final shift = Duration(minutes: newTod - oldTod);
                      await repo.updateAppointmentSeries(
                        targets,
                        title: cleanTitle,
                        timeOfDayShift: shift,
                        durationMinutes: durationMinutes,
                        locationNotes: cleanNotes,
                        updateLocationNotes: true,
                        blockCategory: selectedCategory,
                      );
                    }

                    if (nav.mounted) nav.pop();
                    if (messenger.mounted) {
                      messenger.showSnackBar(
                        const SnackBar(
                          content: Text('Alterações salvas com sucesso!'),
                        ),
                      );
                    }
                  },
                  child: const Text('Salvar Alterações'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _showBlockFittingModal(BuildContext context, AppointmentEntry block) {
    String selectedSlotType = 'revisita'; // 'revisita', 'estudo', 'atividade'
    String? selectedPersonId;
    String? selectedStudyId;
    String selectedModality = 'Testemunho Informal';
    int slotDurationMinutes = 30;
    bool useManualStartTime = false;

    final allInitial = ref.read(appointmentsStreamProvider).value ?? [];
    final initialChildren = MinistrySchedulePolicy.childrenOfBlock(
      block,
      allInitial,
    );
    DateTime slotStart = initialChildren.isNotEmpty
        ? initialChildren.last.endTime
        : block.startTime;
    if (!slotStart.isBefore(block.endTime)) {
      slotStart = block.startTime;
    }

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Consumer(
        builder: (ctx, innerRef, _) {
          final allAppts =
              innerRef.watch(appointmentsStreamProvider).value ?? [];
          final people = innerRef.watch(peopleStreamProvider).value ?? [];
          final studies = innerRef.watch(studiesStreamProvider).value ?? [];
          final participants =
              innerRef.watch(studyParticipantsStreamProvider).value ?? [];

          final liveBlock =
              allAppts.where((a) => a.id == block.id).firstOrNull ?? block;
          final fittedChildren = MinistrySchedulePolicy.childrenOfBlock(
            liveBlock,
            allAppts,
          );
          final capacity = MinistrySchedulePolicy.blockCapacity(
            liveBlock,
            allAppts,
          );

          final eligiblePeople =
              people
                  .where(
                    (p) =>
                        p.deletedAt == null && p.status != 'revisita_passada',
                  )
                  .toList()
                ..sort((a, b) => a.name.compareTo(b.name));
          final activeStudies = studies
              .where((s) => s.deletedAt == null && s.status == 'ativo')
              .toList();

          if (!useManualStartTime) {
            slotStart = fittedChildren.isNotEmpty
                ? fittedChildren.last.endTime
                : liveBlock.startTime;
            if (!slotStart.isBefore(liveBlock.endTime)) {
              slotStart = liveBlock.startTime;
            }
          }

          return StatefulBuilder(
            builder: (ctx, setSheetState) {
              final progress = capacity.totalMinutes > 0
                  ? (capacity.usedMinutes / capacity.totalMinutes).clamp(
                      0.0,
                      1.0,
                    )
                  : 0.0;
              return SafeArea(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(ctx).size.height * 0.9,
                  ),
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      18,
                      16,
                      MediaQuery.of(ctx).viewInsets.bottom + 20,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.view_timeline_outlined,
                              color: AppTheme.primaryBlue,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Encaixar no Bloco: ${liveBlock.title}',
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  Text(
                                    '${AppDateUtils.formatDate(liveBlock.startTime)} • ${AppDateUtils.formatTime(liveBlock.startTime)} às ${AppDateUtils.formatTime(liveBlock.endTime)} (${capacity.totalMinutes}m)',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: AppTheme.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.close),
                              onPressed: () => Navigator.pop(ctx),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        LinearProgressIndicator(
                          value: progress,
                          minHeight: 8,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${capacity.usedMinutes} min encaixados (${fittedChildren.length} atividades) • Restam ${capacity.remainingMinutes} min livres neste bloco',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: capacity.remainingMinutes > 0
                                ? AppTheme.successGreen
                                : AppTheme.alertAmber,
                          ),
                        ),
                        const Divider(height: 22),
                        const Text(
                          'Adicionar dentro deste horário:',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        SegmentedButton<String>(
                          segments: const [
                            ButtonSegment(
                              value: 'revisita',
                              label: Text('Revisita'),
                              icon: Icon(
                                Icons.person_pin_circle_outlined,
                                size: 16,
                              ),
                            ),
                            ButtonSegment(
                              value: 'estudo',
                              label: Text('Estudo'),
                              icon: Icon(Icons.menu_book_outlined, size: 16),
                            ),
                            ButtonSegment(
                              value: 'atividade',
                              label: Text('Atividade'),
                              icon: Icon(
                                Icons.record_voice_over_outlined,
                                size: 16,
                              ),
                            ),
                          ],
                          selected: {selectedSlotType},
                          onSelectionChanged: (s) {
                            setSheetState(() {
                              selectedSlotType = s.first;
                              slotDurationMinutes = selectedSlotType == 'estudo'
                                  ? 45
                                  : 30;
                            });
                          },
                        ),
                        const SizedBox(height: 12),
                        if (selectedSlotType == 'revisita') ...[
                          SearchableDropdownFormField<String?>(
                            isExpanded: true,
                            initialValue: selectedPersonId,
                            decoration: const InputDecoration(
                              labelText: 'Escolher Morador / Revisita *',
                            ),
                            items: eligiblePeople
                                .map(
                                  (p) => DropdownMenuItem<String?>(
                                    value: p.id,
                                    child: Text(
                                      '${p.name} (${p.status})${p.address != null ? " — ${p.address}" : ""}',
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: (v) =>
                                setSheetState(() => selectedPersonId = v),
                          ),
                        ] else if (selectedSlotType == 'estudo') ...[
                          SearchableDropdownFormField<String?>(
                            isExpanded: true,
                            initialValue: selectedStudyId,
                            decoration: const InputDecoration(
                              labelText: 'Escolher Estudo Bíblico *',
                            ),
                            items: activeStudies
                                .map(
                                  (s) => DropdownMenuItem<String?>(
                                    value: s.id,
                                    child: Text(s.title),
                                  ),
                                )
                                .toList(),
                            onChanged: (v) =>
                                setSheetState(() => selectedStudyId = v),
                          ),
                        ] else ...[
                          SearchableDropdownFormField<String>(
                            isExpanded: true,
                            initialValue: selectedModality,
                            decoration: const InputDecoration(
                              labelText: 'Modalidade no Bloco',
                            ),
                            items: const [
                              DropdownMenuItem(
                                value: 'Testemunho Informal',
                                child: Text('💬 Testemunho Informal'),
                              ),
                              DropdownMenuItem(
                                value: 'De Casa em Casa',
                                child: Text('🏠 De Casa em Casa'),
                              ),
                              DropdownMenuItem(
                                value: 'Testemunho Público (Carrinho)',
                                child: Text('🛒 Testemunho Público'),
                              ),
                              DropdownMenuItem(
                                value: 'Cartas e Telefone',
                                child: Text('✉️ Cartas / Telefone'),
                              ),
                            ],
                            onChanged: (v) {
                              if (v != null) {
                                setSheetState(() => selectedModality = v);
                              }
                            },
                          ),
                        ],
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                icon: const Icon(Icons.access_time, size: 16),
                                label: Text(
                                  'Início: ${AppDateUtils.formatTime(slotStart)}',
                                ),
                                onPressed: () async {
                                  final t = await showTimePicker(
                                    context: ctx,
                                    initialTime: TimeOfDay.fromDateTime(
                                      slotStart,
                                    ),
                                  );
                                  if (t != null) {
                                    setSheetState(() {
                                      useManualStartTime = true;
                                      slotStart = DateTime(
                                        liveBlock.startTime.year,
                                        liveBlock.startTime.month,
                                        liveBlock.startTime.day,
                                        t.hour,
                                        t.minute,
                                      );
                                    });
                                  }
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: DropdownButtonFormField<int>(
                                initialValue: slotDurationMinutes,
                                decoration: const InputDecoration(
                                  labelText: 'Tempo',
                                ),
                                items: const [
                                  DropdownMenuItem(
                                    value: 15,
                                    child: Text('15 min'),
                                  ),
                                  DropdownMenuItem(
                                    value: 20,
                                    child: Text('20 min'),
                                  ),
                                  DropdownMenuItem(
                                    value: 30,
                                    child: Text('30 min'),
                                  ),
                                  DropdownMenuItem(
                                    value: 45,
                                    child: Text('45 min'),
                                  ),
                                  DropdownMenuItem(
                                    value: 60,
                                    child: Text('1h (60m)'),
                                  ),
                                  DropdownMenuItem(
                                    value: 90,
                                    child: Text('1h30'),
                                  ),
                                  DropdownMenuItem(
                                    value: 120,
                                    child: Text('2h'),
                                  ),
                                ],
                                onChanged: (v) {
                                  if (v != null) {
                                    setSheetState(
                                      () => slotDurationMinutes = v,
                                    );
                                  }
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton.icon(
                            icon: const Icon(Icons.add_task),
                            label: Text(
                              slotDurationMinutes > capacity.remainingMinutes &&
                                      capacity.remainingMinutes > 0
                                  ? 'Encaixar (excede ${slotDurationMinutes - capacity.remainingMinutes}m do bloco)'
                                  : 'Encaixar neste Horário',
                            ),
                            onPressed: () async {
                              String title;
                              String? pId;
                              String? sId;
                              String? loc;
                              String cat;

                              if (selectedSlotType == 'revisita') {
                                final p = eligiblePeople
                                    .where((e) => e.id == selectedPersonId)
                                    .firstOrNull;
                                if (p == null) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('Selecione uma revisita.'),
                                    ),
                                  );
                                  return;
                                }
                                title = 'Revisita: ${p.name}';
                                pId = p.id;
                                loc = p.address;
                                cat =
                                    MinistrySchedulePolicy.categoryRevisitaSlot;
                              } else if (selectedSlotType == 'estudo') {
                                final st = activeStudies
                                    .where((e) => e.id == selectedStudyId)
                                    .firstOrNull;
                                if (st == null) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('Selecione um estudo.'),
                                    ),
                                  );
                                  return;
                                }
                                final primaryPart = participants
                                    .where(
                                      (pt) =>
                                          pt.studyId == st.id &&
                                          pt.deletedAt == null,
                                    )
                                    .firstOrNull;
                                title = 'Estudo Bíblico: ${st.title}';
                                sId = st.id;
                                pId = primaryPart?.personId;
                                cat = MinistrySchedulePolicy.categoryStudySlot;
                              } else {
                                title = selectedModality;
                                cat =
                                    MinistrySchedulePolicy.categoryActivitySlot;
                              }

                              final repo = ref.read(repositoryProvider);
                              await repo.createAppointment(
                                personId: pId,
                                studyId: sId,
                                title: title,
                                startTime: slotStart,
                                endTime: slotStart.add(
                                  Duration(minutes: slotDurationMinutes),
                                ),
                                durationMinutes: slotDurationMinutes,
                                status: 'confirmado',
                                locationNotes: loc,
                                parentBlockId: liveBlock.id,
                                blockCategory: cat,
                              );
                              setSheetState(() {
                                useManualStartTime = false;
                                selectedPersonId = null;
                                selectedStudyId = null;
                              });
                            },
                          ),
                        ),
                        if (fittedChildren.isNotEmpty) ...[
                          const Divider(height: 24),
                          const Text(
                            'Cronograma Encaixado:',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 8),
                          ...fittedChildren.map((child) {
                            final isDone = child.status == 'realizado';
                            return Card(
                              margin: const EdgeInsets.only(bottom: 6),
                              child: ListTile(
                                dense: true,
                                leading: Text(
                                  AppDateUtils.formatTime(child.startTime),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12,
                                    color: AppTheme.primaryBlue,
                                  ),
                                ),
                                title: Text(
                                  child.title,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    decoration: isDone
                                        ? TextDecoration.lineThrough
                                        : null,
                                  ),
                                ),
                                subtitle: Text(
                                  '${child.durationMinutes} min${child.locationNotes != null ? " • ${child.locationNotes}" : ""}',
                                  style: const TextStyle(fontSize: 11),
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      icon: Icon(
                                        isDone
                                            ? Icons.check_circle
                                            : Icons.check_circle_outline,
                                        color: AppTheme.successGreen,
                                        size: 20,
                                      ),
                                      onPressed: () async {
                                        await ref
                                            .read(repositoryProvider)
                                            .updateAppointment(
                                              child.copyWith(
                                                status: isDone
                                                    ? 'confirmado'
                                                    : 'realizado',
                                              ),
                                            );
                                      },
                                    ),
                                    IconButton(
                                      icon: const Icon(
                                        Icons.delete_outline,
                                        color: AppTheme.alertRed,
                                        size: 20,
                                      ),
                                      onPressed: () async {
                                        await ref
                                            .read(repositoryProvider)
                                            .deleteAppointment(child.id);
                                      },
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }),
                        ],
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
