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
  static void givenInsideBusinessHours_whenGetEnqueueDelayInMinutes_thenReturnsDefaultDelay() {
    // Arrange
    insert as system new ApexJobConfig__c(Enabled__c = true, EnqueueDelayOutsideBusinessHours__c = 5);
    final ApexJobConfigServiceImpl sut = sutWithBusinessHoursOutside(false);

    // Act
    final Integer result = sut.getEnqueueDelayInMinutes();

    // Assert
    Assert.areEqual(1, result, 'Should return the default delay inside business hours whatever the config');
  }

  @IsTest
  static void givenConfiguredDelay_whenGetEnqueueDelayInMinutes_thenConfiguredOutsideBusinessHours() {
    // Arrange
    insert as system new ApexJobConfig__c(Enabled__c = true, EnqueueDelayOutsideBusinessHours__c = 5);
    final ApexJobConfigServiceImpl sut = sutWithBusinessHoursOutside(true);

    // Act
    final Integer result = sut.getEnqueueDelayInMinutes();

    // Assert
    Assert.areEqual(5, result, 'Should return the configured delay outside business hours');
  }

  @IsTest
  static void givenDelayAboveMaximum_whenGetEnqueueDelayInMinutes_thenClampedToMaximumOutsideBusinessHours() {
    // Arrange
    insert as system new ApexJobConfig__c(Enabled__c = true, EnqueueDelayOutsideBusinessHours__c = 20);
    final ApexJobConfigServiceImpl sut = sutWithBusinessHoursOutside(true);

    // Act
    final Integer result = sut.getEnqueueDelayInMinutes();

    // Assert
    Assert.areEqual(10, result, 'Should clamp a delay above the maximum to the maximum outside business hours');
  }

  @IsTest
  static void givenNegativeDelay_whenGetEnqueueDelayInMinutes_thenClampedToZeroOutsideBusinessHours() {
    // Arrange
    insert as system new ApexJobConfig__c(Enabled__c = true, EnqueueDelayOutsideBusinessHours__c = -5);
    final ApexJobConfigServiceImpl sut = sutWithBusinessHoursOutside(true);

    // Act
    final Integer result = sut.getEnqueueDelayInMinutes();

    // Assert
    Assert.areEqual(0, result, 'Should clamp a negative delay to zero outside business hours');
  }

  @IsTest
  static void givenZeroDelay_whenGetEnqueueDelayInMinutes_thenZeroOutsideBusinessHours() {
    // Arrange
    insert as system new ApexJobConfig__c(Enabled__c = true, EnqueueDelayOutsideBusinessHours__c = 0);
    final ApexJobConfigServiceImpl sut = sutWithBusinessHoursOutside(true);

    // Act
    final Integer result = sut.getEnqueueDelayInMinutes();

    // Assert
    Assert.areEqual(0, result, 'Should return zero outside business hours when configured as zero');
  }

  @IsTest
  static void givenMaximumDelay_whenGetEnqueueDelayInMinutes_thenMaximumOutsideBusinessHours() {
    // Arrange
    insert as system new ApexJobConfig__c(Enabled__c = true, EnqueueDelayOutsideBusinessHours__c = 10);
    final ApexJobConfigServiceImpl sut = sutWithBusinessHoursOutside(true);

    // Act
    final Integer result = sut.getEnqueueDelayInMinutes();

    // Assert
    Assert.areEqual(10, result, 'Should keep the maximum delay outside business hours');
  }

  @IsTest
  static void givenNoConfig_whenGetEnqueueDelayInMinutes_thenReturnsDefaultDelay() {
    // Arrange
    final ApexJobConfigServiceImpl sut = sutWithBusinessHoursOutside(true);

    // Act
    final Integer result = sut.getEnqueueDelayInMinutes();

    // Assert
    Assert.areEqual(1, result, 'Should return default delay (1) outside business hours when no config exists');
  }

  @IsTest
  static void givenDefaultConstruction_whenGetEnqueueDelayInMinutes_thenReturnsDefaultDelay() {
    // Arrange
    final ApexJobConfigServiceImpl sut = new ApexJobConfigServiceImpl();

    // Act
    final Integer result = sut.getEnqueueDelayInMinutes();

    // Assert
    Assert.areEqual(1, result, 'Should return the default delay whatever the org business hours when no config exists');
  }

  private static ApexJobConfigServiceImpl sutWithBusinessHoursOutside(final Boolean outside) {
    final Mock businessHoursMock = Mock.forType(BusinessHoursService.class);
    businessHoursMock.spyOn('isOutsideBusinessHours').returns(outside);
    final Mock factoryMock = Mock.forType(ApexJobFactory.class);
    factoryMock.spyOn('getBusinessHoursService').returns((BusinessHoursService) businessHoursMock.stub);
    return new ApexJobConfigServiceImpl((ApexJobFactory) factoryMock.stub);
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
