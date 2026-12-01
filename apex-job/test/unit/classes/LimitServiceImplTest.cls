@IsTest
private class LimitServiceImplTest {
  // literal on purpose: the reserve the engine needs for its lease write is exactly one statement and one row
  private static final Integer EXPECTED_RESERVE = 1;
  // literal on purpose: the engine keeps 3% of the CPU time and the heap for itself
  private static final Decimal EXPECTED_BUFFER = 0.97;
  private static final Integer UNITS_SPENT = 2;
  private static final Integer CPU_BURNED_IN_MS = 200;
  private static final Integer CPU_TOLERANCE_IN_MS = 20;
  private static final Integer HEAP_HELD = 1000000;
  private static final Integer HEAP_TOLERANCE = 20000;
  private static final Integer MAX_SPINS = 5000000;
  private static final String ACCOUNT_NAME = 'Available Account';
  private static final Integer SINGLE_STATEMENT = 1;

  private enum Spending {
    QUERY,
    AGGREGATE_QUERY,
    SOSL_QUERY,
    QUEUEABLE,
    FUTURE,
    CALLOUT,
    APEX_CURSOR,
    QUERY_LOCATOR,
    EMAIL,
    MOBILE_PUSH
  }

  @IsTest
  static void givenService_whenStartSnapshot_thenSnapshotIsInitialized() {
    // Arrange
    LimitServiceImpl sut = new LimitServiceImpl();

    // Act
    sut.startSnapshot();

    // Assert
    LimitsUsage snapshotResult = sut.stopSnapshot();
    Assert.isNotNull(snapshotResult, 'Snapshot result should not be null after startSnapshot is called');
  }

  @IsTest
  static void givenSnapshotStarted_whenStopSnapshot_thenReturnsUsageDifference() {
    // Arrange
    LimitServiceImpl sut = new LimitServiceImpl();

    // Act
    sut.startSnapshot();

    // Simulate some governor limit consumption by performing operations
    List<Account> accounts = new List<Account>();
    for (Integer i = 0; i < 5; i++) {
      accounts.add(new Account(Name = 'Test Account ' + i));
    }
    insert as system accounts;

    // Query to consume SOQL limits
    List<Account> queriedAccounts = [SELECT Id, Name FROM Account WHERE Name LIKE 'Test Account%' WITH SYSTEM_MODE];
    Assert.areEqual(accounts.size(), queriedAccounts.size(), 'Every inserted account should be queried');

    LimitsUsage snapshotResult = sut.stopSnapshot();

    // Assert
    Assert.isNotNull(snapshotResult, 'Snapshot result should not be null');
    Assert.isTrue(snapshotResult.cpuTime >= 0, 'CPU time should be non-negative');
    Assert.isTrue(snapshotResult.heapSize >= 0, 'Heap size should be non-negative');
    Assert.isTrue(snapshotResult.callout >= 0, 'Callout should be non-negative');
    Assert.areEqual(0, snapshotResult.calloutTime, 'Callout time should be 0 for snapshot');
    Assert.isTrue(snapshotResult.publishImmediateDml >= 0, 'Publish immediate DML should be non-negative');
    Assert.isTrue(snapshotResult.dmlRows >= 0, 'DML rows should be non-negative');
    Assert.isTrue(snapshotResult.dmlStatements >= 0, 'DML statements should be non-negative');
    Assert.isTrue(snapshotResult.queryRows >= 0, 'Query rows should be non-negative');
    Assert.isTrue(snapshotResult.queries >= 0, 'Queries should be non-negative');
    Assert.isTrue(snapshotResult.soslQueries >= 0, 'SOQL queries should be non-negative');
    Assert.isTrue(snapshotResult.futureCalls >= 0, 'Future calls should be non-negative');
    Assert.isTrue(snapshotResult.aggregateQueries >= 0, 'Aggregate queries should be non-negative');
    Assert.isTrue(snapshotResult.apexCursorRows >= 0, 'Apex cursor rows should be non-negative');
    Assert.isTrue(snapshotResult.fetchCallsOnApexCursor >= 0, 'Fetch calls on apex cursor should be non-negative');
    Assert.isTrue(snapshotResult.emailInvocations >= 0, 'Email invocations should be non-negative');
    Assert.isTrue(snapshotResult.mobilePushApexCalls >= 0, 'Mobile push apex calls should be non-negative');
    Assert.isTrue(snapshotResult.queryLocatorRows >= 0, 'Query locator rows should be non-negative');
  }

  @IsTest
  static void givenMultipleServiceInstances_whenCreated_thenInstancesAreIndependent() {
    // Arrange
    LimitServiceImpl sut1 = new LimitServiceImpl();
    LimitServiceImpl sut2 = new LimitServiceImpl();

    // Act
    Test.startTest();
    sut1.startSnapshot();

    // Only perform operations that affect service1
    List<Account> accounts = new List<Account>();
    accounts.add(new Account(Name = 'Test Account Service1'));
    insert as system accounts;

    LimitsUsage snapshot1 = sut1.stopSnapshot();

    // service2 should have independent state
    sut2.startSnapshot();
    LimitsUsage snapshot2 = sut2.stopSnapshot();
    Test.stopTest();

    // Assert
    Assert.areNotEqual(snapshot1, snapshot2, 'Service1 snapshot should not be equal to Service2 snapshot');
  }

  @IsTest
  static void givenCpuBurned_whenGetAvailableLimits_thenCpuTimeIsTheBufferedRemainder() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();
    Test.startTest();
    burnCpuUntil(CPU_BURNED_IN_MS);

    // Act
    final LimitsUsage result = sut.getAvailableLimits();

    // Assert
    final Integer expected = (Integer) ((Limits.getLimitCpuTime() - Limits.getCpuTime()) * EXPECTED_BUFFER);
    Assert.isTrue(Math.abs(expected - result.cpuTime) <= CPU_TOLERANCE_IN_MS, 'CPU time should be the remainder reduced by the buffer. Expected: ' + expected + ', Actual: ' + result.cpuTime);
  }

  @IsTest
  static void givenHeapHeld_whenGetAvailableLimits_thenHeapSizeIsTheBufferedRemainder() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();
    Test.startTest();
    final String held = 'x'.repeat(HEAP_HELD);

    // Act
    final LimitsUsage result = sut.getAvailableLimits();

    // Assert
    final Integer expected = (Integer) ((Limits.getLimitHeapSize() - Limits.getHeapSize()) * EXPECTED_BUFFER);
    Assert.areEqual(HEAP_HELD, held.length(), 'The held string should stay alive');
    Assert.isTrue(Math.abs(expected - result.heapSize) <= HEAP_TOLERANCE, 'Heap size should be the remainder reduced by the buffer. Expected: ' + expected + ', Actual: ' + result.heapSize);
  }

  @IsTest
  static void givenDmlSpent_whenGetAvailableLimits_thenReservesOneDmlStatementAndRow() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();
    insertAccounts(UNITS_SPENT);

    // Act
    final LimitsUsage result = sut.getAvailableLimits();

    // Assert
    Assert.areEqual(SINGLE_STATEMENT, Limits.getDmlStatements(), 'The accounts should cost one statement');
    Assert.areEqual(UNITS_SPENT, Limits.getDmlRows(), 'Every account should cost one row');
    Assert.areEqual(Limits.getLimitDmlStatements() - Limits.getDmlStatements() - EXPECTED_RESERVE, result.dmlStatements, 'One DML statement should be reserved for the engine');
    Assert.areEqual(Limits.getLimitDmlRows() - Limits.getDmlRows() - EXPECTED_RESERVE, result.dmlRows, 'One DML row should be reserved for the engine');
  }

  @IsTest
  static void givenQueriesSpent_whenGetAvailableLimits_thenQueriesAndRowsAreTheLimitsMinusTheUsage() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();
    insertAccounts(1);
    Test.startTest();
    spendUnits(Spending.QUERY);

    // Act
    final LimitsUsage result = sut.getAvailableLimits();

    // Assert
    Assert.areEqual(UNITS_SPENT, Limits.getQueries(), 'Every query should be counted');
    Assert.areEqual(UNITS_SPENT, Limits.getQueryRows(), 'Every row should be counted');
    Assert.areEqual(Limits.getLimitQueries() - Limits.getQueries(), result.queries, 'Queries should be the limit minus the usage');
    Assert.areEqual(Limits.getLimitQueryRows() - Limits.getQueryRows(), result.queryRows, 'Query rows should be the limit minus the usage');
  }

  @IsTest
  static void givenAggregateQueriesSpent_whenGetAvailableLimits_thenAggregateQueriesAreTheLimitMinusTheUsage() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();
    insertAccounts(1);
    Test.startTest();
    spendUnits(Spending.AGGREGATE_QUERY);

    // Act
    final LimitsUsage result = sut.getAvailableLimits();

    // Assert
    Assert.areEqual(UNITS_SPENT, Limits.getAggregateQueries(), 'Every aggregate query should be counted');
    Assert.areEqual(Limits.getLimitAggregateQueries() - Limits.getAggregateQueries(), result.aggregateQueries, 'Aggregate queries should be the limit minus the usage');
  }

  @IsTest
  static void givenSoslQueriesSpent_whenGetAvailableLimits_thenSoslQueriesAreTheLimitMinusTheUsage() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();
    insertAccounts(1);
    Test.startTest();
    spendUnits(Spending.SOSL_QUERY);

    // Act
    final LimitsUsage result = sut.getAvailableLimits();

    // Assert
    Assert.areEqual(UNITS_SPENT, Limits.getSoslQueries(), 'Every search should be counted');
    Assert.areEqual(Limits.getLimitSoslQueries() - Limits.getSoslQueries(), result.soslQueries, 'Sosl queries should be the limit minus the usage');
  }

  @IsTest
  static void givenQueryLocatorsSpent_whenGetAvailableLimits_thenQueryLocatorRowsAreTheLimitMinusTheUsage() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();
    insertAccounts(1);
    Test.startTest();
    spendUnits(Spending.QUERY_LOCATOR);

    // Act
    final LimitsUsage result = sut.getAvailableLimits();

    // Assert
    Assert.areEqual(UNITS_SPENT, Limits.getQueryLocatorRows(), 'Every located row should be counted');
    Assert.areEqual(Limits.getLimitQueryLocatorRows() - Limits.getQueryLocatorRows(), result.queryLocatorRows, 'Query locator rows should be the limit minus the usage');
  }

  @IsTest
  static void givenApexCursorsSpent_whenGetAvailableLimits_thenCursorRowsAndFetchesAreTheLimitsMinusTheUsage() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();
    insertAccounts(1);
    Test.startTest();
    spendUnits(Spending.APEX_CURSOR);

    // Act
    final LimitsUsage result = sut.getAvailableLimits();

    // Assert
    Assert.areEqual(UNITS_SPENT, Limits.getApexCursorRows(), 'Every cursor row should be counted');
    Assert.areEqual(UNITS_SPENT, Limits.getFetchCallsOnApexCursor(), 'Every fetch should be counted');
    Assert.areEqual(Limits.getLimitApexCursorRows() - Limits.getApexCursorRows(), result.apexCursorRows, 'Cursor rows should be the limit minus the usage');
    Assert.areEqual(Limits.getLimitFetchCallsOnApexCursor() - Limits.getFetchCallsOnApexCursor(), result.fetchCallsOnApexCursor, 'Cursor fetches should be the limit minus the usage');
  }

  @IsTest
  static void givenJobsEnqueued_whenGetAvailableLimits_thenQueueableJobsAreTheLimitMinusTheUsage() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();
    Test.startTest();
    spendUnits(Spending.QUEUEABLE);

    // Act
    final LimitsUsage result = sut.getAvailableLimits();

    // Assert
    Assert.areEqual(UNITS_SPENT, Limits.getQueueableJobs(), 'Every job should be counted');
    Assert.areEqual(Limits.getLimitQueueableJobs() - Limits.getQueueableJobs(), result.queueableJobs, 'Queueable jobs should be the limit minus the usage');
  }

  @IsTest
  static void givenFutureCallsSpent_whenGetAvailableLimits_thenFutureCallsAreTheLimitMinusTheUsage() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();
    Test.startTest();
    spendUnits(Spending.FUTURE);

    // Act
    final LimitsUsage result = sut.getAvailableLimits();

    // Assert
    Assert.areEqual(UNITS_SPENT, Limits.getFutureCalls(), 'Every future call should be counted');
    Assert.areEqual(Limits.getLimitFutureCalls() - Limits.getFutureCalls(), result.futureCalls, 'Future calls should be the limit minus the usage');
  }

  @IsTest
  static void givenCalloutsSpent_whenGetAvailableLimits_thenCalloutsAreTheLimitMinusTheUsage() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();
    Test.setMock(HttpCalloutMock.class, new CalloutMock());
    Test.startTest();
    spendUnits(Spending.CALLOUT);

    // Act
    final LimitsUsage result = sut.getAvailableLimits();

    // Assert
    Assert.areEqual(UNITS_SPENT, Limits.getCallouts(), 'Every callout should be counted');
    Assert.areEqual(Limits.getLimitCallouts() - Limits.getCallouts(), result.callout, 'Callouts should be the limit minus the usage');
  }

  @IsTest
  static void givenEmailsSent_whenGetAvailableLimits_thenEmailInvocationsAreTheLimitMinusTheUsage() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();
    Test.startTest();
    spendUnits(Spending.EMAIL);

    // Act
    final LimitsUsage result = sut.getAvailableLimits();

    // Assert
    Assert.areEqual(UNITS_SPENT, Limits.getEmailInvocations(), 'Every sending should be counted');
    Assert.areEqual(Limits.getLimitEmailInvocations() - Limits.getEmailInvocations(), result.emailInvocations, 'Email invocations should be the limit minus the usage');
  }

  @IsTest
  static void givenMobilePushesSpent_whenGetAvailableLimits_thenMobilePushCallsAreTheLimitMinusTheUsage() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();
    Test.startTest();
    spendUnits(Spending.MOBILE_PUSH);

    // Act
    final LimitsUsage result = sut.getAvailableLimits();

    // Assert
    Assert.areEqual(UNITS_SPENT, Limits.getMobilePushApexCalls(), 'Every push should be counted');
    Assert.areEqual(Limits.getLimitMobilePushApexCalls() - Limits.getMobilePushApexCalls(), result.mobilePushApexCalls, 'Mobile push calls should be the limit minus the usage');
  }

  @IsTest
  static void givenNothingPublished_whenGetAvailableLimits_thenPublishImmediateDmlIsTheWholeLimit() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();

    // Act
    final LimitsUsage result = sut.getAvailableLimits();

    // Assert
    Assert.areEqual(Limits.getLimitPublishImmediateDml(), result.publishImmediateDml, 'Nothing was published, so the whole limit should be left');
  }

  @IsTest
  static void givenFreshTransaction_whenHasDmlRoom_thenTrue() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();

    // Act
    final Boolean result = sut.hasDmlRoom();

    // Assert
    Assert.isTrue(result, 'A fresh transaction should have DML room');
  }

  @IsTest
  static void givenEveryDmlStatementUsed_whenHasDmlRoom_thenFalse() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();
    useEveryDmlStatement();

    // Act
    final Boolean result = sut.hasDmlRoom();

    // Assert
    Assert.isFalse(result, 'No DML room should be left once every statement is used');
  }

  @IsTest
  static void givenEveryDmlRowUsed_whenHasDmlRoom_thenFalse() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();
    useEveryDmlRow();

    // Act
    final Boolean result = sut.hasDmlRoom();

    // Assert
    Assert.isTrue(Limits.getDmlStatements() < Limits.getLimitDmlStatements(), 'Statements should be left');
    Assert.isFalse(result, 'No DML room should be left once every row is used');
  }

  // each savepoint counts as one DML statement and writes no row
  private static void useEveryDmlStatement() {
    if (Limits.getDmlStatements() >= Limits.getLimitDmlStatements()) {
      return;
    }
    Database.setSavepoint();
    useEveryDmlStatement();
  }

  // a refused row still counts, and refusing it costs almost no CPU time
  private static void useEveryDmlRow() {
    final Id unknownId = TestDataFactory.generateUniqueFakeId(Account.SObjectType);
    final List<Id> unknownIds = new List<Id>();
    for (Integer i = 0; i < Limits.getLimitDmlRows(); i++) {
      unknownIds.add(unknownId);
    }
    Database.delete(unknownIds, false, AccessLevel.USER_MODE);
  }

  private static void insertAccounts(final Integer count) {
    final List<Account> accounts = new List<Account>();
    for (Integer i = 0; i < count; i++) {
      accounts.add(new Account(Name = ACCOUNT_NAME));
    }
    insert as user accounts;
  }

  private static void spendUnits(final Spending kind) {
    for (Integer i = 0; i < UNITS_SPENT; i++) {
      spendOne(kind);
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
    message.setToAddresses(new List<String>{ 'available@example.com' });
    message.setSubject('available');
    message.setPlainTextBody('available');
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
