@IsTest
private class ApexJobResultTest {
  private static final String MESSAGE = 'Too many DML statements: 151';
  private static final String STACK_TRACE = 'Class.Processor.run: line 12, column 1';

  @IsTest
  static void givenMessageAndStackTrace_whenToString_thenBothOnSeparateLines() {
    // Arrange
    final ApexJobResult.ApexJobError sut = new ApexJobResult.ApexJobError(MESSAGE, STACK_TRACE);

    // Act
    final String result = sut.toString();

    // Assert
    Assert.areEqual(MESSAGE + '\n' + STACK_TRACE, result, 'Should join the message and the stack trace with a line break');
  }

  @IsTest
  static void givenBlankMessageAndStackTrace_whenToString_thenStackTraceOnly() {
    // Arrange
    final ApexJobResult.ApexJobError sut = new ApexJobResult.ApexJobError(' ', STACK_TRACE);

    // Act
    final String result = sut.toString();

    // Assert
    Assert.areEqual(STACK_TRACE, result, 'Should leave out a blank message');
  }

  @IsTest
  static void givenMessageAndBlankStackTrace_whenToString_thenMessageOnly() {
    // Arrange
    final ApexJobResult.ApexJobError sut = new ApexJobResult.ApexJobError(MESSAGE, '');

    // Act
    final String result = sut.toString();

    // Assert
    Assert.areEqual(MESSAGE, result, 'Should leave out a blank stack trace');
  }

  @IsTest
  static void givenNullMessageAndNullStackTrace_whenToString_thenEmpty() {
    // Arrange
    final ApexJobResult.ApexJobError sut = new ApexJobResult.ApexJobError(null, null);

    // Act
    final String result = sut.toString();

    // Assert
    Assert.areEqual('', result, 'Should be empty when there is nothing to report');
  }
}
