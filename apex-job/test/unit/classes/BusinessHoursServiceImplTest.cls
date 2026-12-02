@IsTest
private class BusinessHoursServiceImplTest {
  @IsTest
  static void givenDefaultBusinessHours_whenIsOutsideBusinessHours_thenNegatesIsWithinNow() {
    // Arrange
    final BusinessHoursService sut = new BusinessHoursServiceImpl();
    final BusinessHours defaultHours = [SELECT Id FROM BusinessHours WHERE IsDefault = TRUE AND IsActive = TRUE WITH USER_MODE];
    final Boolean insideBefore = BusinessHours.isWithin(defaultHours.Id, Datetime.now());

    // Act
    final Boolean result = sut.isOutsideBusinessHours();

    // Assert
    final Boolean insideAfter = BusinessHours.isWithin(defaultHours.Id, Datetime.now());
    // The hours may change between the two reads: only a stable state proves the agreement.
    if (insideBefore == insideAfter) {
      Assert.areEqual(!insideBefore, result, 'Should be outside exactly when the default hours do not contain now');
    }
  }
}
