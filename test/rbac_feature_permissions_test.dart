/*
Tujuan: Mengunci hak fitur mobile sesuai permission dan capability server, tanpa nama role.
Caller: Flutter test runner.
Dependensi: SessionManager, page action policies, model PR/WOV/warehouse.
Main Functions: main.
Side Effects: Memori test saja.
*/
import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/core/session/session_manager.dart';
import 'package:sm_system/features/work_order/presentation/pages/work_order_page.dart';
import 'package:sm_system/features/work_order/presentation/pages/wo_detail_page.dart';
import 'package:sm_system/features/pr/data/models/pr_header.dart';
import 'package:sm_system/features/pr/presentation/pages/pr_detail_page.dart';
import 'package:sm_system/features/wov/data/models/wov_order.dart';
import 'package:sm_system/features/wov/presentation/pages/wov_detail_page.dart';
import 'package:sm_system/features/warehouse_request/presentation/pages/warehouse_request_page.dart';
class AuditSession extends SessionManager {
 AuditSession(this.grants,{this.enabled=true});
 final List<String> grants;
 final bool enabled;
 @override bool get mobileEnabled => enabled;
 @override bool get isKdAccess => false;
 @override bool get isGlobalAccess => true;
 @override bool hasPerm(String code)=>grants.contains(code);
 @override bool hasAnyPerm(List<String> codes)=>codes.any(grants.contains);
}
void main(){
 test('GLOBAL can create work order only with its DB grant',(){
  expect(canCreateWorkOrder(AuditSession([Perms.woCreate])),isTrue);
  expect(canCreateWorkOrder(AuditSession([])),isFalse);
  expect(canCreateWorkOrder(AuditSession([Perms.woCreate],enabled:false)),isFalse);
 });
 test('Work Order stages require grant rather than bucket identity',(){
  expect(canActOnWorkOrderStage(AuditSession([Perms.woCreate]),'PENDING_KD_TARGET'),isTrue);
  expect(canActOnWorkOrderStage(AuditSession([]),'PENDING_KD_TARGET'),isFalse);
  expect(canActOnWorkOrderStage(AuditSession([Perms.woApproveAdvisor]),'PENDING_ADVISOR'),isTrue);
  expect(canActOnWorkOrderStage(AuditSession([Perms.woApprovePm]),'APPROVED'),isFalse);
 });
 test('PR approval requires both permission and server allowed action',(){
  final allowed=PRHeader.fromJson({'reqId':'PR','accTracking':'PENDING_ADV','canApprove':true});
  final denied=PRHeader.fromJson({'reqId':'PR','accTracking':'PENDING_ADV','canApprove':false});
  expect(canApprovePurchaseRequest(AuditSession([Perms.prApprove]),allowed),isTrue);
  expect(canApprovePurchaseRequest(AuditSession([]),allowed),isFalse);
  expect(canApprovePurchaseRequest(AuditSession([Perms.prApprove]),denied),isFalse);
  expect(canApprovePurchaseRequest(AuditSession([Perms.prApprove]),PRHeader(reqId:'PR',accTracking:'PENDING_ADV')),isFalse);
 });
 test('WOV approval requires both permission and server allowed action',(){
  final allowed=WOVOrder.fromJson({'reqId':'WOV','acc_tracking':'PENDING_PM','canApprove':true});
  expect(canApproveVendorOrder(AuditSession([Perms.vendorApprove]),allowed),isTrue);
  expect(canApproveVendorOrder(AuditSession([]),allowed),isFalse);
  expect(canApproveVendorOrder(AuditSession([Perms.vendorApprove]),WOVOrder(reqId:'WOV',accTracking:'PENDING_PM')),isFalse);
 });
 test('warehouse request no longer granted to every logged in user',(){
  expect(canRequestWarehouse(AuditSession([])),isFalse);
  expect(canRequestWarehouse(AuditSession([Perms.warehouseRequest])),isTrue);
  expect(canRequestWarehouse(AuditSession([Perms.warehouseRequest],enabled:false)),isFalse);
 });
}
