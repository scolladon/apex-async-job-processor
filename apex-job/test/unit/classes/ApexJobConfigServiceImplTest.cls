@IsTest
private class ApexJobConfigServiceImplTest {
  @IsTest
  static void givenOrgDefaultsWithLease_whenGetConfig_thenReturnsLeaseFields() {
    // Arrange
    final Id leaseJobId = TestDataFactory.generateUniqueFakeId(AsyncApexJob.SObjectType);
    final Datetime leaseSince = Datetime.newInstanceGmt(2026, 1, 2, 3, 4, 5);
    insert as system new ApexJobConfig__c(Enabled__c = true, ExecutorLeaseJobId__c = leaseJobId, ExecutorLeaseSince__c = leaseSince);
    final ApexJobConfigService sut = new ApexJobConfigServiceImpl();

    // Act
    final ApexJobConfig__c result = sut.getConfig();

    // Assert
    Assert.areEqual(String.valueOf(leaseJobId), result.ExecutorLeaseJobId__c, 'The lease job id should round-trip');
    Assert.areEqual(leaseSince, result.ExecutorLeaseSince__c, 'The lease start should round-trip');
  }

  @IsTest
  static void givenSystemEnabled_whenIsSystemEnabled_thenReturnsTrue() {
    // Arrange
    final ApexJobConfig__c config = new ApexJobConfig__c(Enabled__c = true);
    insert as system config;
    final ApexJobConfigServiceImpl service = new ApexJobConfigServiceImpl();

    // Act
    final Boolean result = service.isSystemEnabled();

    // Assert
    Assert.isTrue(result, 'The system should be enabled');
  }

  @IsTest
  static void givenSystemDisabled_whenIsSystemEnabled_thenReturnsFalse() {
    // Arrange
    final ApexJobConfig__c config = new ApexJobConfig__c(Enabled__c = false);
    insert as system config;
    final ApexJobConfigServiceImpl service = new ApexJobConfigServiceImpl();

    // Act
    final Boolean result = service.isSystemEnabled();

    // Assert
    Assert.isFalse(result, 'The system should not be enabled');
  }

  @IsTest
  static void givenConfigEnabledAfterFirstRead_whenIsSystemEnabled_thenReturnsTrue() {
    // Arrange
    final ApexJobConfig__c config = new ApexJobConfig__c(Enabled__c = false);
    insert as system config;
    final ApexJobConfigServiceImpl sut = new ApexJobConfigServiceImpl();
    sut.isSystemEnabled();
    config.Enabled__c = true;
    update as system config;

    // Act
    final Boolean result = sut.isSystemEnabled();

    // Assert
    Assert.isTrue(result, 'The system should reflect the configuration updated in the same transaction');
  }

  @IsTest
  static void givenSystemNotConfigured_whenIsSystemEnabled_thenReturnsFalse() {
    // Arrange
    final ApexJobConfigServiceImpl service = new ApexJobConfigServiceImpl();

    // Act
    final Boolean result = service.isSystemEnabled();

    // Assert
    Assert.isFalse(result, 'The system should not be enabled');
  }

  @IsTest
  static void givenConfiguredDelay_whenGetEnqueueDelayInMinutes_thenDefaultInsideBusinessHoursAndConfiguredOutside() {
    // Arrange
    final Integer configuredDelay = 5;
    insert as system new ApexJobConfig__c(Enabled__c = true, EnqueueDelayOutsideBusinessHours__c = configuredDelay);
    final ApexJobConfigServiceImpl sut = new ApexJobConfigServiceImpl();

    // Act
    final Integer result = sut.getEnqueueDelayInMinutes();

    // Assert
    Assert.areEqual(expectedDelay(configuredDelay), result, 'Should return the default delay inside business hours and the configured one outside');
  }

  @IsTest
  static void givenDelayAboveMaximum_whenGetEnqueueDelayInMinutes_thenClampedToMaximumOutsideBusinessHours() {
    // Arrange
    final Integer maximumDelay = 10;
    insert as system new ApexJobConfig__c(Enabled__c = true, EnqueueDelayOutsideBusinessHours__c = 20);
    final ApexJobConfigServiceImpl sut = new ApexJobConfigServiceImpl();

    // Act
    final Integer result = sut.getEnqueueDelayInMinutes();

    // Assert
    Assert.areEqual(expectedDelay(maximumDelay), result, 'Should clamp a delay above the maximum to the maximum outside business hours');
  }

  @IsTest
  static void givenNegativeDelay_whenGetEnqueueDelayInMinutes_thenClampedToZeroOutsideBusinessHours() {
    // Arrange
    final Integer minimumDelay = 0;
    insert as system new ApexJobConfig__c(Enabled__c = true, EnqueueDelayOutsideBusinessHours__c = -5);
    final ApexJobConfigServiceImpl sut = new ApexJobConfigServiceImpl();

    // Act
    final Integer result = sut.getEnqueueDelayInMinutes();

    // Assert
    Assert.areEqual(expectedDelay(minimumDelay), result, 'Should clamp a negative delay to zero outside business hours');
  }

  @IsTest
  static void givenNoConfig_whenGetEnqueueDelayInMinutes_thenReturnsDefaultDelay() {
    // Arrange
    final Integer expectedDefaultDelay = 1;
    final ApexJobConfigServiceImpl service = new ApexJobConfigServiceImpl();

    // Act
    final Integer result = service.getEnqueueDelayInMinutes();

    // Assert
    Assert.areEqual(expectedDefaultDelay, result, 'Should return default delay (1) when no config exists');
  }

  @IsTest
  static void givenZeroDelay_whenGetEnqueueDelayInMinutes_thenZeroOutsideBusinessHours() {
    // Arrange
    final Integer zeroDelay = 0;
    insert as system new ApexJobConfig__c(Enabled__c = true, EnqueueDelayOutsideBusinessHours__c = zeroDelay);
    final ApexJobConfigServiceImpl sut = new ApexJobConfigServiceImpl();

    // Act
    final Integer result = sut.getEnqueueDelayInMinutes();

    // Assert
    Assert.areEqual(expectedDelay(zeroDelay), result, 'Should return zero outside business hours when configured as zero');
  }

  @IsTest
  static void givenMaximumDelay_whenGetEnqueueDelayInMinutes_thenMaximumOutsideBusinessHours() {
    // Arrange
    final Integer maximumDelay = 10;
    insert as system new ApexJobConfig__c(Enabled__c = true, EnqueueDelayOutsideBusinessHours__c = maximumDelay);
    final ApexJobConfigServiceImpl sut = new ApexJobConfigServiceImpl();

    // Act
    final Integer result = sut.getEnqueueDelayInMinutes();

    // Assert
    Assert.areEqual(expectedDelay(maximumDelay), result, 'Should keep the maximum delay outside business hours');
  }

  // The engine reads the org's default business hours, which a test cannot set: the expectation follows the hours the org has now.
  private static Integer expectedDelay(final Integer outsideBusinessHoursDelay) {
    final BusinessHours defaultHours = [SELECT Id FROM BusinessHours WHERE IsDefault = TRUE AND IsActive = TRUE WITH USER_MODE];
    return BusinessHours.isWithin(defaultHours.Id, Datetime.now()) ? ApexJobConstant.DEFAULT_IDLE_ENQUEUE_DELAY_IN_MINUTES : outsideBusinessHoursDelay;
  }

  @IsTest
  static void givenLoggerClassNameSet_whenGetLoggerClassName_thenReturnsIt() {
    // Arrange
    insert as system new ApexJobConfig__c(LoggerClassName__c = 'SomeLogger');
    final ApexJobConfigServiceImpl sut = new ApexJobConfigServiceImpl();

    // Act
    final String result = sut.getLoggerClassName();

    // Assert
    Assert.areEqual('SomeLogger', result, 'The configured logger class name should be returned');
  }

  @IsTest
  static void givenNoConfig_whenGetLoggerClassName_thenReturnsNull() {
    // Arrange
    final ApexJobConfigServiceImpl sut = new ApexJobConfigServiceImpl();

    // Act
    final String result = sut.getLoggerClassName();

    // Assert
    Assert.isNull(result, 'No configured logger class name should yield null');
  }
}
