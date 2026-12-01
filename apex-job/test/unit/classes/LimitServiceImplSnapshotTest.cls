@IsTest
private class LimitServiceImplSnapshotTest {
  private static final Integer UNITS_BEFORE_SNAPSHOT = 2;
  private static final Integer UNITS_IN_SNAPSHOT = 3;
  private static final Integer MAX_CALLOUT_TIME_IN_MS = 120000;
  private static final Integer MIN_CALLOUT_DURATION_IN_MS = 5;
  private static final Integer CPU_BEFORE_SNAPSHOT_IN_MS = 200;
  private static final Integer CPU_IN_SNAPSHOT_IN_MS = 50;
  private static final Integer HEAP_BEFORE_SNAPSHOT = 400000;
  private static final Integer HEAP_IN_SNAPSHOT = 100000;
  private static final Integer MAX_SPINS = 5000000;
  private static final String ACCOUNT_NAME = 'Snapshot Account';

  private enum Spending {
    QUERY,
    AGGREGATE_QUERY,
    SOSL_QUERY,
    DML,
    QUEUEABLE,
    FUTURE,
    CALLOUT,
    APEX_CURSOR,
    QUERY_LOCATOR,
    EMAIL,
    MOBILE_PUSH
  }

  @IsTest
  static void givenQueriesBeforeSnapshot_whenStopSnapshot_thenQueriesAndQueryRowsAreTheSnapshotDelta() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();

    // Act
    final LimitsUsage result = measure(sut, Spending.QUERY);

    // Assert
    Assert.areEqual(UNITS_IN_SNAPSHOT, result.queries, 'queries must be the delta of the snapshot');
    Assert.areEqual(UNITS_IN_SNAPSHOT, result.queryRows, 'query rows must be the delta of the snapshot');
  }

  @IsTest
  static void givenAggregateQueriesBeforeSnapshot_whenStopSnapshot_thenAggregateQueriesAreTheSnapshotDelta() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();

    // Act
    final LimitsUsage result = measure(sut, Spending.AGGREGATE_QUERY);

    // Assert
    Assert.areEqual(UNITS_IN_SNAPSHOT, result.aggregateQueries, 'aggregate queries must be the delta of the snapshot');
  }

  @IsTest
  static void givenSoslQueriesBeforeSnapshot_whenStopSnapshot_thenSoslQueriesAreTheSnapshotDelta() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();

    // Act
    final LimitsUsage result = measure(sut, Spending.SOSL_QUERY);

    // Assert
    Assert.areEqual(UNITS_IN_SNAPSHOT, result.soslQueries, 'sosl queries must be the delta of the snapshot');
  }

  @IsTest
  static void givenDmlBeforeSnapshot_whenStopSnapshot_thenDmlStatementsAndRowsAreTheSnapshotDelta() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();

    // Act
    final LimitsUsage result = measure(sut, Spending.DML);

    // Assert
    Assert.areEqual(UNITS_IN_SNAPSHOT, result.dmlStatements, 'dml statements must be the delta of the snapshot');
    Assert.areEqual(UNITS_IN_SNAPSHOT, result.dmlRows, 'dml rows must be the delta of the snapshot');
  }

  @IsTest
  static void givenEnqueuedJobsBeforeSnapshot_whenStopSnapshot_thenQueueableJobsAreTheSnapshotDelta() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();

    // Act
    final LimitsUsage result = measure(sut, Spending.QUEUEABLE);

    // Assert
    Assert.areEqual(UNITS_IN_SNAPSHOT, result.queueableJobs, 'queueable jobs must be the delta of the snapshot');
  }

  @IsTest
  static void givenFutureCallsBeforeSnapshot_whenStopSnapshot_thenFutureCallsAreTheSnapshotDelta() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();

    // Act
    final LimitsUsage result = measure(sut, Spending.FUTURE);

    // Assert
    Assert.areEqual(UNITS_IN_SNAPSHOT, result.futureCalls, 'future calls must be the delta of the snapshot');
  }

  @IsTest
  static void givenApexCursorBeforeSnapshot_whenStopSnapshot_thenCursorRowsAndFetchesAreTheSnapshotDelta() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();

    // Act
    final LimitsUsage result = measure(sut, Spending.APEX_CURSOR);

    // Assert
    Assert.areEqual(UNITS_IN_SNAPSHOT, result.apexCursorRows, 'apex cursor rows must be the delta of the snapshot');
    Assert.areEqual(UNITS_IN_SNAPSHOT, result.fetchCallsOnApexCursor, 'apex cursor fetches must be the delta of the snapshot');
  }

  @IsTest
  static void givenQueryLocatorsBeforeSnapshot_whenStopSnapshot_thenQueryLocatorRowsAreTheSnapshotDelta() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();

    // Act
    final LimitsUsage result = measure(sut, Spending.QUERY_LOCATOR);

    // Assert
    Assert.areEqual(UNITS_IN_SNAPSHOT, result.queryLocatorRows, 'query locator rows must be the delta of the snapshot');
  }

  @IsTest
  static void givenEmailsBeforeSnapshot_whenStopSnapshot_thenEmailInvocationsAreTheSnapshotDelta() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();

    // Act
    final LimitsUsage result = measure(sut, Spending.EMAIL);

    // Assert
    Assert.areEqual(UNITS_IN_SNAPSHOT, result.emailInvocations, 'email invocations must be the delta of the snapshot');
  }

  @IsTest
  static void givenMobilePushesBeforeSnapshot_whenStopSnapshot_thenMobilePushCallsAreTheSnapshotDelta() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();

    // Act
    final LimitsUsage result = measure(sut, Spending.MOBILE_PUSH);

    // Assert
    Assert.areEqual(UNITS_IN_SNAPSHOT, result.mobilePushApexCalls, 'mobile push calls must be the delta of the snapshot');
  }

  @IsTest
  static void givenCalloutsBeforeSnapshot_whenStopSnapshot_thenCalloutsAndCalloutTimeAreTheSnapshotDelta() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();
    final Long windowStart = System.currentTimeMillis();

    // Act
    final LimitsUsage result = measure(sut, Spending.CALLOUT);
    final Long window = System.currentTimeMillis() - windowStart;

    // Assert
    Assert.areEqual(UNITS_IN_SNAPSHOT, result.callout, 'callouts must be the delta of the snapshot');
    Assert.isTrue(result.calloutTime >= MIN_CALLOUT_DURATION_IN_MS - 1, 'callout time must cover the wait inside the snapshot: ' + result.calloutTime);
    Assert.isTrue(result.calloutTime <= window, 'callout time must not exceed the window around the snapshot: ' + result.calloutTime + ' > ' + window);
  }

  @IsTest
  static void givenCalloutSnapshot_whenGetAvailableLimits_thenCalloutTimeIsTheBudgetMinusTheConsumedTime() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();
    final LimitsUsage consumed = measure(sut, Spending.CALLOUT);

    // Act
    final LimitsUsage result = sut.getAvailableLimits();

    // Assert
    Assert.areEqual(MAX_CALLOUT_TIME_IN_MS - consumed.calloutTime, result.calloutTime, 'available callout time must be the budget minus the consumed time');
  }

  @IsTest
  static void givenNoSnapshotYet_whenGetAvailableLimits_thenCalloutTimeIsTheWholeBudget() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();

    // Act
    final LimitsUsage result = sut.getAvailableLimits();

    // Assert
    Assert.areEqual(MAX_CALLOUT_TIME_IN_MS, result.calloutTime, 'available callout time must be the whole budget before any callout');
  }

  @IsTest
  static void givenCpuBurnedBeforeSnapshot_whenStopSnapshot_thenCpuTimeIsWithinTheSnapshotWindow() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();
    Test.startTest();
    burnCpuUntil(CPU_BEFORE_SNAPSHOT_IN_MS);
    final Integer windowStart = Limits.getCpuTime();

    // Act
    sut.startSnapshot();
    burnCpuUntil(Limits.getCpuTime() + CPU_IN_SNAPSHOT_IN_MS);
    final LimitsUsage result = sut.stopSnapshot();
    final Integer window = Limits.getCpuTime() - windowStart;

    // Assert
    Assert.isTrue(result.cpuTime >= CPU_IN_SNAPSHOT_IN_MS, 'cpu time must cover what the snapshot burned: ' + result.cpuTime);
    Assert.isTrue(result.cpuTime <= window, 'cpu time must not exceed the window around the snapshot: ' + result.cpuTime + ' > ' + window);
  }

  @IsTest
  static void givenHeapHeldBeforeSnapshot_whenStopSnapshot_thenHeapSizeIsWithinTheSnapshotWindow() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();
    Test.startTest();
    final String heldBefore = 'x'.repeat(HEAP_BEFORE_SNAPSHOT);
    final Integer windowStart = Limits.getHeapSize();

    // Act
    sut.startSnapshot();
    final String heldInside = 'y'.repeat(HEAP_IN_SNAPSHOT);
    final LimitsUsage result = sut.stopSnapshot();
    final Integer window = Limits.getHeapSize() - windowStart;

    // Assert
    Assert.areEqual(HEAP_BEFORE_SNAPSHOT + HEAP_IN_SNAPSHOT, heldBefore.length() + heldInside.length(), 'the held strings must stay alive');
    Assert.isTrue(result.heapSize >= HEAP_IN_SNAPSHOT, 'heap size must cover what the snapshot held: ' + result.heapSize);
    Assert.isTrue(result.heapSize <= window, 'heap size must not exceed the window around the snapshot: ' + result.heapSize + ' > ' + window);
  }

  private static LimitsUsage measure(final LimitServiceImpl sut, final Spending kind) {
    insertAccountUnlessCallout(kind);
    Test.startTest();
    spend(kind, UNITS_BEFORE_SNAPSHOT);
    sut.startSnapshot();
    spend(kind, UNITS_IN_SNAPSHOT);
    return sut.stopSnapshot();
  }

  // A callout is refused once DML is pending in the transaction.
  private static void insertAccountUnlessCallout(final Spending kind) {
    if (kind != Spending.CALLOUT) {
      insert as user new Account(Name = ACCOUNT_NAME);
    }
  }

  private static void spend(final Spending kind, final Integer units) {
    if (kind == Spending.CALLOUT) {
      Test.setMock(HttpCalloutMock.class, new CalloutMock());
    }
    for (Integer i = 0; i < units; i++) {
      spendOne(kind);
    }
    if (kind == Spending.CALLOUT) {
      waitForClockToAdvance();
    }
  }

  private static void spendOne(final Spending kind) {
    switch on kind {
      when QUERY {
        Assert.areEqual(1, [SELECT Id FROM Account WITH USER_MODE LIMIT 1].size(), 'the account is expected');
      }
      when AGGREGATE_QUERY {
        Assert.areEqual(1, [SELECT Id, (SELECT Id FROM Contacts) FROM Account WITH USER_MODE LIMIT 1].size(), 'the account is expected');
      }
      when SOSL_QUERY {
        Assert.areEqual(1, [FIND :ACCOUNT_NAME IN NAME FIELDS RETURNING Account(Id LIMIT 1) WITH USER_MODE].size(), 'the search result is expected');
      }
      when DML {
        insert as user new Account(Name = ACCOUNT_NAME);
      }
      when QUEUEABLE {
        System.enqueueJob(new NoopQueueable());
      }
      when FUTURE {
        spendFutureCall();
      }
      when CALLOUT {
        Assert.areEqual(200, new Http().send(new HttpRequest()).getStatusCode(), 'the mock answers every callout');
      }
      when APEX_CURSOR {
        Assert.areEqual(1, Database.getCursor('SELECT Id FROM Account').fetch(0, 1).size(), 'the account is expected');
      }
      when QUERY_LOCATOR {
        Assert.isNotNull(Database.getQueryLocator('SELECT Id FROM Account'), 'a locator is expected');
      }
      when EMAIL {
        sendEmail();
      }
      when MOBILE_PUSH {
        pushToUnknownApp();
      }
    }
  }

  // A future call can only be spent through an @Future method.
  @SuppressWarnings('PMD.AvoidFutureAnnotation')
  @Future
  private static void spendFutureCall() {
    Assert.isNotNull(UserInfo.getUserId(), 'the future context runs as a user');
  }

  private static void sendEmail() {
    final Messaging.SingleEmailMessage message = new Messaging.SingleEmailMessage();
    message.setToAddresses(new List<String>{ 'snapshot@example.com' });
    message.setSubject('snapshot');
    message.setPlainTextBody('snapshot');
    Messaging.sendEmail(new List<Messaging.SingleEmailMessage>{ message });
  }

  // The platform counts the call even though it refuses the unknown connected application.
  private static void pushToUnknownApp() {
    final Messaging.PushNotification push = new Messaging.PushNotification();
    push.setPayload(new Map<String, Object>());
    try {
      push.send('unknown', new Set<String>{ UserInfo.getUserId() });
    } catch (NoAccessException refused) {
      Assert.isNotNull(refused.getMessage(), 'the platform names why it refuses the application');
    }
  }

  private static void burnCpuUntil(final Integer targetInMs) {
    Integer spins = 0;
    while (Limits.getCpuTime() < targetInMs && spins < MAX_SPINS) {
      spins++;
    }
  }

  private static void waitForClockToAdvance() {
    final Long startedAt = System.currentTimeMillis();
    Integer spins = 0;
    while (System.currentTimeMillis() - startedAt < MIN_CALLOUT_DURATION_IN_MS && spins < MAX_SPINS) {
      spins++;
    }
  }

  private class NoopQueueable implements Queueable {
    public void execute(final QueueableContext context) {
      Assert.isNotNull(context, 'the platform gives a context');
    }
  }

  private class CalloutMock implements HttpCalloutMock {
    public HttpResponse respond(final HttpRequest request) {
      final HttpResponse response = new HttpResponse();
      response.setStatusCode(200);
      return response;
    }
  }
}
