import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sairo_mobile/core/api_client.dart';
import 'package:sairo_mobile/core/api_error.dart';
import 'package:sairo_mobile/core/write_policy.dart';
import 'package:sairo_mobile/features/auth/auth_repository.dart';
import 'package:sairo_mobile/features/auth/session_info.dart';
import 'package:sairo_mobile/features/home/home_summary.dart';
import 'package:sairo_mobile/features/home/calendar_api.dart';
import 'package:sairo_mobile/features/customers/customer_api.dart';
import 'package:sairo_mobile/features/properties/property_api.dart';
import 'package:sairo_mobile/features/properties/property_photo_picker.dart';
import 'package:sairo_mobile/features/visits/visit_api.dart';
import 'package:sairo_mobile/features/notifications/notification_api.dart';
import 'package:sairo_mobile/features/tasks/task_api.dart';
import 'package:sairo_mobile/features/office/office_api.dart';
import 'package:sairo_mobile/features/records/record_api.dart';

void check(bool ok) {
  if (!ok) throw StateError('unexpected result');
}

void main() {
  test('Mobile + isolated owner and employee accounts', () async {
    const origin = 'http://127.0.0.1:8080';
    check(
      Platform.environment['E2E_API_ORIGIN'] == origin &&
          Platform.environment['GITHUB_ACTIONS'] == 'true',
    );
    final world = jsonDecode(
      File(Platform.environment['E2E_JOURNEY_WORLD']!).readAsStringSync(),
    );
    final sample = File('frontend/e2e-real/support/flows.ts')
        .readAsStringSync();
    final pw = jsonDecode(
      RegExp(r'export const PASSWORD = ("[^"]+");').firstMatch(sample)![1]!,
    );
    final client = ApiClient(baseUrl: origin);
    addTearDown(client.dispose);
    final auth = AuthRepository(client);
    final tasks = TaskRepository(client);
    final customers = CustomerRepository(client);
    final properties = PropertyRepository(client);
    final token = CancelToken();
    final office = world['a']['officeId'] as int;
    final errors = <String>[];
    Future<void> run(String name, Future<void> Function() call) async {
      try {
        await call();
        stdout.writeln('WORLD_OK $name');
      } catch (e) {
        final safe = e is ApiError && RegExp(r'^[A-Z_]+$').hasMatch(e.code)
            ? e.code
            : 'unavailable';
        stdout.writeln('WORLD_FAIL $name $safe');
        errors.add(name);
      }
    }

    Future<SessionInfo> login(dynamic user, OfficeRole role) async {
      await auth.login(user['email'], pw);
      client.startNewSession();
      final session = await auth.fetchSession();
      check(
        session.officeId == office &&
            session.role == role &&
            session.canViewBusinessData,
      );
      return session;
    }

    Future<void> logout() async {
      await auth.logout();
      await auth.clearLocalSession();
      client.startNewSession();
    }

    final owner = await login(world['a']['owner'], OfficeRole.owner);
    stdout.writeln('WORLD_OK owner');
    final self = await tasks.myMembership(owner, token);
    final records = RecordRepository(client, owner);
    await run('home', () async {
      await HomeRepository(client).fetch(token);
    });
    await run('calendar', () async {
      await CalendarRepository(client).fetch(DateTime.now(), token);
    });
    await run('notice', () async {
      await NotificationRepository(client)
          .list(page: 0, unreadOnly: false, cancel: token);
    });
    await run('visits', () async {
      await VisitRepository(client, office).list(VisitFilter.pending, 0, token);
    });
    await run('roster', () async {
      check((await tasks.assignees(owner, token)).length >= 3);
    });
    await run('membership', () async {
      await OfficeApi(client, owner).pending(0, token);
    });
    await run('subscription', () async {
      await records.detail(RecordKind.subscription, owner, null, token);
    });
    for (final kind in [RecordKind.contracts, RecordKind.privacy]) {
      await run(kind.name, () async {
        await records.list(kind: kind, active: owner, page: 0, cancel: token);
      });
    }
    await run('task', () async {
      final id = await tasks.createTask(
        draft: TaskDraft(
          title: '합성 업무',
          assigneeId: self.membershipId,
          dueDate: DateTime.now()
              .toUtc()
              .add(const Duration(days: 3))
              .toIso8601String()
              .substring(0, 10),
        ),
        session: owner,
        self: self,
        cancel: token,
      );
      final items = await tasks.list(
        page: 0,
        status: TaskStatusFilter.all,
        officeId: office,
        cancel: token,
      );
      check(items.items.any((task) => task.taskId == id));
    });
    await run('customer', () async {
      final id = await customers.register(
        {
          'name': '앱합성고객',
          'phone': '010-0000-0000',
          'dataSource': '직접 입력',
          'dataPurpose': '매물 상담',
          'retentionUntil': '2027-03-01',
          'processingBasis': 'CONSENT',
          'isCorporation': false,
          'managingMembershipId': self.membershipId,
        },
        IdempotencyKeys().newKey(),
        office,
      );
      final item = await customers.detail(id, token);
      check(item.name == '앱합성고객');
      await customers.update(item, {'memo': '합성 업무 확인'});
      check((await customers.detail(id, token)).memo == '합성 업무 확인');
      check(
        (await customers.list(
          keyword: '앱합성',
          officeId: office,
          cancel: token,
        )).items.isNotEmpty,
      );
    });
    int? property;
    await run('property', () async {
      final category = (await properties.categories(token)).first;
      property = await properties.registerDraft(
        {
          'name': '합성시험건물',
          'categoryId': category.id,
          'managingMembershipId': self.membershipId,
        },
        IdempotencyKeys().newKey(),
        office,
      );
      final item = await properties.detail(property!, token);
      check(item.name == '합성시험건물');
      await properties.update(item, {'name': '합성시험수정'});
      check((await properties.detail(property!, token)).name == '합성시험수정');
      check(
        (await properties.list(
          keyword: '합성시험',
          officeId: office,
          cancel: token,
        )).items.isNotEmpty,
      );
    });
    await run('photo', () async {
      final item = await properties.detail(property!, token);
      final bytes = File('android/app/src/main/res/mipmap-hdpi/ic_launcher.png')
          .readAsBytesSync();
      final id = await properties.uploadPhoto(
        item,
        propertyPhotoForm(bytes),
        token,
      );
      final fresh = await properties.detail(property!, token);
      check(fresh.storedPhotos.single.id == id);
      check(fresh.storedPhotos.single.objectKey.startsWith('properties/$property/'));
      // The isolated object store never issues a signed S3 preview.
      check(fresh.photos.single == null);
    });
    await logout();
    await run('employee', () async {
      final employee = await login(world['deputy'], OfficeRole.deputy);
      check(!employee.canViewPropertiesAndCustomers);
      await tasks.myMembership(employee, token);
      await HomeRepository(client).fetch(token);
      await logout();
    });
    check(errors.isEmpty);
    stdout.writeln('WORLD_OK done');
  }, timeout: const Timeout(Duration(minutes: 3)));
}
