import 'package:flutter/material.dart';

import '../core/node_certificates.dart';
import 'node_brief.dart';

class NodeCertificateWindowView extends StatelessWidget {
  const NodeCertificateWindowView({
    super.key,
    required this.node,
    required this.report,
    required this.days,
    required this.change,
    required this.back,
  });
  final String node;
  final CertificateExpiryWindow report;
  final int days;
  final ValueChanged<int> change;
  final VoidCallback back;

  static String _time(DateTime at) =>
      '${at.toIso8601String().replaceFirst('T', ' ').replaceFirst(RegExp(r'\.000Z$'), '').replaceFirst(RegExp(r'Z$'), '')} UTC';

  @override
  Widget build(BuildContext context) => NodeBriefScaffold(
    appBar: AppBar(
      title: const Text(
        'Certificate expiry window',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      leading: BackButton(onPressed: back),
    ),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          NodeBriefLeafMasthead(name: node),
          Text('Read accepted: ${_time(report.from)}'),
          const Text(
            'Which stored certificate end dates fall in the selected window? This is not a live TLS check or a renewal reminder.',
          ),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final n in CertificatePlanning.allowedDays)
                ChoiceChip(
                  label: Text('$n days'),
                  selected: n == days,
                  onSelected: (_) => change(n),
                ),
            ],
          ),
          Text('Window end (excluded): ${_time(report.until)}'),
          for (final e in report.entries)
            NodeBriefRow(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    e.certificate.kind.label,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(switch (e.band) {
                    CertificateEndBand.before => 'End date before this read.',
                    CertificateEndBand.inside => 'End date in this window.',
                    CertificateEndBand.later =>
                      'End date at or after the window end.',
                    CertificateEndBand.unknown => 'End date not reported.',
                  }),
                  if (e.certificate.expires case final end?)
                    Text('Reported end: ${_time(end)}'),
                  if (e.startsAfterRead == true)
                    Text(
                      'Reported start is after this read: ${_time(e.certificate.starts!)}',
                    ),
                  if (e.startsAfterRead == null)
                    const Text('Start date not reported.'),
                ],
              ),
            ),
          const Text(
            'Only returned certificate roles are shown. An omitted role is not evidence of absence.',
          ),
        ],
      ),
    ),
  );
}
