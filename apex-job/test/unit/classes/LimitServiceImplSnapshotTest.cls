@IsTest
private class LimitServiceImplSnapshotTest {
  private static final Integer UNITS_BEFORE_SNAPSHOT = 2;
  private static final Integer UNITS_IN_SNAPSHOT = 3;
  private static final Integer MAX_CALLOUT_TIME_IN_MS = 120000;
  private static final Integer CPU_BEFORE_SNAPSHOT_IN_MS = 200;
  private static final Integer CPU_IN_SNAPSHOT_IN_MS = 50;
  private static final Integer HEAP_BEFORE_SNAPSHOT = 400000;
  private static final Integer HEAP_IN_SNAPSHOT = 100000;

  @IsTest
  static void givenQueriesBeforeSnapshot_whenStopSnapshot_thenQueriesAndQueryRowsAreTheSnapshotDelta() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();

    // Act
    final LimitsUsage result = measure(sut, LimitSpender.Spending.QUERY);

    // Assert
    Assert.areEqual(UNITS_IN_SNAPSHOT, result.queries, 'queries must be the delta of the snapshot');
    Assert.areEqual(UNITS_IN_SNAPSHOT, result.queryRows, 'query rows must be the delta of the snapshot');
  }

  @IsTest
  static void givenAggregateQueriesBeforeSnapshot_whenStopSnapshot_thenAggregateQueriesAreTheSnapshotDelta() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();

    // Act
    final LimitsUsage result = measure(sut, LimitSpender.Spending.AGGREGATE_QUERY);

    // Assert
    Assert.areEqual(UNITS_IN_SNAPSHOT, result.aggregateQueries, 'aggregate queries must be the delta of the snapshot');
  }

  @IsTest
  static void givenSoslQueriesBeforeSnapshot_whenStopSnapshot_thenSoslQueriesAreTheSnapshotDelta() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();

    // Act
    final LimitsUsage result = measure(sut, LimitSpender.Spending.SOSL_QUERY);

    // Assert
    Assert.areEqual(UNITS_IN_SNAPSHOT, result.soslQueries, 'sosl queries must be the delta of the snapshot');
  }

  @IsTest
  static void givenDmlBeforeSnapshot_whenStopSnapshot_thenDmlStatementsAndRowsAreTheSnapshotDelta() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();

    // Act
    final LimitsUsage result = measure(sut, LimitSpender.Spending.DML);

    // Assert
    Assert.areEqual(UNITS_IN_SNAPSHOT, result.dmlStatements, 'dml statements must be the delta of the snapshot');
    Assert.areEqual(UNITS_IN_SNAPSHOT, result.dmlRows, 'dml rows must be the delta of the snapshot');
  }

  @IsTest
  static void givenEnqueuedJobsBeforeSnapshot_whenStopSnapshot_thenQueueableJobsAreTheSnapshotDelta() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();

    // Act
    final LimitsUsage result = measure(sut, LimitSpender.Spending.QUEUEABLE);

    // Assert
    Assert.areEqual(UNITS_IN_SNAPSHOT, result.queueableJobs, 'queueable jobs must be the delta of the snapshot');
  }

  @IsTest
  static void givenFutureCallsBeforeSnapshot_whenStopSnapshot_thenFutureCallsAreTheSnapshotDelta() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();

    // Act
    final LimitsUsage result = measure(sut, LimitSpender.Spending.FUTURE);

    // Assert
    Assert.areEqual(UNITS_IN_SNAPSHOT, result.futureCalls, 'future calls must be the delta of the snapshot');
  }

  @IsTest
  static void givenApexCursorBeforeSnapshot_whenStopSnapshot_thenCursorRowsAndFetchesAreTheSnapshotDelta() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();

    // Act
    final LimitsUsage result = measure(sut, LimitSpender.Spending.APEX_CURSOR);

    // Assert
    Assert.areEqual(UNITS_IN_SNAPSHOT, result.apexCursorRows, 'apex cursor rows must be the delta of the snapshot');
    Assert.areEqual(UNITS_IN_SNAPSHOT, result.fetchCallsOnApexCursor, 'apex cursor fetches must be the delta of the snapshot');
  }

  @IsTest
  static void givenQueryLocatorsBeforeSnapshot_whenStopSnapshot_thenQueryLocatorRowsAreTheSnapshotDelta() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();

    // Act
    final LimitsUsage result = measure(sut, LimitSpender.Spending.QUERY_LOCATOR);

    // Assert
    Assert.areEqual(UNITS_IN_SNAPSHOT, result.queryLocatorRows, 'query locator rows must be the delta of the snapshot');
  }

  @IsTest
  static void givenEmailsBeforeSnapshot_whenStopSnapshot_thenEmailInvocationsAreTheSnapshotDelta() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();

    // Act
    final LimitsUsage result = measure(sut, LimitSpender.Spending.EMAIL);

    // Assert
    Assert.areEqual(UNITS_IN_SNAPSHOT, result.emailInvocations, 'email invocations must be the delta of the snapshot');
  }

  @IsTest
  static void givenMobilePushesBeforeSnapshot_whenStopSnapshot_thenMobilePushCallsAreTheSnapshotDelta() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();

    // Act
    final LimitsUsage result = measure(sut, LimitSpender.Spending.MOBILE_PUSH);

    // Assert
    Assert.areEqual(UNITS_IN_SNAPSHOT, result.mobilePushApexCalls, 'mobile push calls must be the delta of the snapshot');
  }

  @IsTest
  static void givenCalloutsBeforeSnapshot_whenStopSnapshot_thenCalloutsAndCalloutTimeAreTheSnapshotDelta() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();
    final Long windowStart = System.currentTimeMillis();

    // Act
    final LimitsUsage result = measure(sut, LimitSpender.Spending.CALLOUT);
    final Long window = System.currentTimeMillis() - windowStart;

    // Assert
    Assert.areEqual(UNITS_IN_SNAPSHOT, result.callout, 'callouts must be the delta of the snapshot');
    Assert.isTrue(result.calloutTime >= LimitSpender.MIN_CALLOUT_DURATION_IN_MS - 1, 'callout time must cover the wait inside the snapshot: ' + result.calloutTime);
    Assert.isTrue(result.calloutTime <= window, 'callout time must not exceed the window around the snapshot: ' + result.calloutTime + ' > ' + window);
  }

  @IsTest
  static void givenCalloutSnapshot_whenGetAvailableLimits_thenCalloutTimeIsTheBudgetMinusTheConsumedTime() {
    // Arrange
    final LimitServiceImpl sut = new LimitServiceImpl();
    final LimitsUsage consumed = measure(sut, LimitSpender.Spending.CALLOUT);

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
    LimitSpender.burnCpuUntil(CPU_BEFORE_SNAPSHOT_IN_MS);
    final Integer windowStart = Limits.getCpuTime();

    // Act
    sut.startSnapshot();
    LimitSpender.burnCpuUntil(Limits.getCpuTime() + CPU_IN_SNAPSHOT_IN_MS);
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

  private static LimitsUsage measure(final LimitServiceImpl sut, final LimitSpender.Spending kind) {
    insertAccountUnlessCallout(kind);
    Test.startTest();
    spend(kind, UNITS_BEFORE_SNAPSHOT);
    sut.startSnapshot();
    spend(kind, UNITS_IN_SNAPSHOT);
    return sut.stopSnapshot();
  }

  // A callout is refused once DML is pending in the transaction.
  private static void insertAccountUnlessCallout(final LimitSpender.Spending kind) {
    if (kind != LimitSpender.Spending.CALLOUT) {
      insert as user new Account(Name = LimitSpender.ACCOUNT_NAME);
    }
  }

  private static void spend(final LimitSpender.Spending kind, final Integer units) {
    if (kind == LimitSpender.Spending.CALLOUT) {
      LimitSpender.mockCallouts();
    }
    for (Integer i = 0; i < units; i++) {
      LimitSpender.spendOne(kind);
    }
    if (kind == LimitSpender.Spending.CALLOUT) {
      LimitSpender.waitForClockToAdvance();
    }
  }
}
