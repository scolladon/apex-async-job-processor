public without sharing class ApexJobLoggerImpl implements ApexJobLogger {
  public void error(String message) {
    // apex-mutation-testing disable next-line VoidMethodCall: the log call only writes System.debug, which no Apex API reads back
    this.log(message, LoggingLevel.ERROR);
  }

  public void debug(String message) {
    // apex-mutation-testing disable next-line VoidMethodCall: the log call only writes System.debug, which no Apex API reads back
    this.log(message, LoggingLevel.DEBUG);
  }

  @SuppressWarnings('PMD.EmptyStatementBlock')
  public void flush() {
  }

  private void log(String message, LoggingLevel level) {
    System.debug(level, message); //NOPMD
  }
}
