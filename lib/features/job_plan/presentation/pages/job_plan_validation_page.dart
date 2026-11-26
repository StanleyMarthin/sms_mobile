/*
Tujuan: Validasi durasi sesi Job Plan tanpa mengubah progres pekerjaan.
Caller: Router /plans/validation dan widget test.
Dependensi: JobPlanVerificationView, JobPlanRepository, JobPlanVerificationStore.
Main Functions: JobPlanValidationPage.
Side Effects: Command validasi disimpan lokal dan dikirim oleh jalur verifikasi bersama.
*/
library;

import 'package:flutter/material.dart';

import '../../data/datasources/job_plan_verification_store.dart';
import '../../domain/entities/job_plan.dart';
import '../../domain/repositories/job_plan_repository.dart';
import '../widgets/job_plan_verification_view.dart';

class JobPlanValidationPage extends StatelessWidget {
  const JobPlanValidationPage({
    super.key,
    this.initialPlans,
    this.repository,
    this.verificationStore,
  });

  final List<JobPlan>? initialPlans;
  final JobPlanRepository? repository;
  final JobPlanVerificationStore? verificationStore;

  @override
  Widget build(BuildContext context) => JobPlanVerificationView(
    initialPlans: initialPlans,
    repository: repository,
    verificationStore: verificationStore,
    finalValidation: true,
  );
}
