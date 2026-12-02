@IsTest
private class SlidingRateWindowOrderTest {
  private static final Integer MAX_ITEMS = 10;
  private static final Long SECOND_MS = 1000L;
  private static final Long T0 = 1764240000000L;
  private static final String EIGHTEEN_DIGIT_END = '100000000000000000';
  private static final String NINETEEN_DIGIT_END = '1000000000000000000';

  @IsTest
  static void givenEighteenDigitEnd_whenParse_thenKept() {
    // Arrange
    final String log = EIGHTEEN_DIGIT_END + ':1;';

    // Act
    final SlidingRateWindow sut = SlidingRateWindow.parse(MAX_ITEMS, log);

    // Assert
    Assert.areEqual(1, sut.itemCount(), 'An end of 18 digits is well formed');
  }

  @IsTest
  static void givenNineteenDigitEnd_whenParse_thenSkipped() {
    // Arrange
    final String log = NINETEEN_DIGIT_END + ':1;';

    // Act
    final SlidingRateWindow sut = SlidingRateWindow.parse(MAX_ITEMS, log);

    // Assert
    Assert.areEqual(0, sut.itemCount(), 'An end of 19 digits is malformed');
  }

  @IsTest
  static void givenTippingEndOneMsPastASecond_whenBlockedUntil_thenNextSecond() {
    // Arrange
    final SlidingRateWindow sut = SlidingRateWindow.parse(MAX_ITEMS, null).record(T0 + 1, MAX_ITEMS);

    // Act
    final Datetime result = sut.blockedUntil();

    // Assert
    Assert.areEqual(Datetime.newInstance(T0 + ApexJobConstant.RATE_WINDOW_MS + SECOND_MS), result, 'A window ending one ms into a second is released at the next second');
  }

  @IsTest
  static void givenSecondEntryEndingOneMsAfterNow_whenRemainingBudget_thenIgnored() {
    // Arrange
    final SlidingRateWindow sut = SlidingRateWindow.parse(MAX_ITEMS, logOf(new List<Long>{ -SECOND_MS, 1L }, new List<Integer>{ 2, 3 }));

    // Act
    final Integer result = sut.remainingBudget(T0);

    // Assert
    Assert.areEqual(MAX_ITEMS - 2, result, 'Every entry is compared with the same reference');
  }

  @IsTest
  static void givenEntryEndingOneMsAfterNow_whenRemainingBudget_thenIgnored() {
    // Arrange
    final SlidingRateWindow sut = SlidingRateWindow.parse(MAX_ITEMS, logOf(new List<Long>{ 1L }, new List<Integer>{ 3 }));

    // Act
    final Integer result = sut.remainingBudget(T0);

    // Assert
    Assert.areEqual(MAX_ITEMS, result, 'An entry ending after the reference is not counted');
  }

  @IsTest
  static void givenReversedLog_whenSerialize_thenAscending() {
    // Arrange
    final SlidingRateWindow sut = SlidingRateWindow.parse(MAX_ITEMS, logOf(new List<Long>{ 3L * SECOND_MS, 2L * SECOND_MS, SECOND_MS, 0L }, new List<Integer>{ 4, 3, 2, 1 }));

    // Act
    final String result = sut.serialize();

    // Assert
    Assert.areEqual(logOf(new List<Long>{ 0L, SECOND_MS, 2L * SECOND_MS, 3L * SECOND_MS }, new List<Integer>{ 1, 2, 3, 4 }), result, 'Entries are ordered by end');
  }

  @IsTest
  static void givenShuffledLog_whenSerialize_thenAscending() {
    // Arrange
    final SlidingRateWindow sut = SlidingRateWindow.parse(MAX_ITEMS, logOf(new List<Long>{ 2L * SECOND_MS, 0L, 3L * SECOND_MS, SECOND_MS }, new List<Integer>{ 3, 1, 4, 2 }));

    // Act
    final String result = sut.serialize();

    // Assert
    Assert.areEqual(logOf(new List<Long>{ 0L, SECOND_MS, 2L * SECOND_MS, 3L * SECOND_MS }, new List<Integer>{ 1, 2, 3, 4 }), result, 'Entries are ordered by end');
  }

  @IsTest
  static void givenTiedEnds_whenSerialize_thenBothKeptWithTheirItems() {
    // Arrange
    final SlidingRateWindow sut = SlidingRateWindow.parse(MAX_ITEMS, logOf(new List<Long>{ SECOND_MS, 0L, SECOND_MS }, new List<Integer>{ 2, 1, 3 }));

    // Act
    final String result = sut.serialize();

    // Assert
    final List<String> texts = result.split(';');
    Assert.areEqual(T0 + ':1', texts[0], 'The earliest end comes first');
    Assert.areEqual(new Set<String>{ (T0 + SECOND_MS) + ':2', (T0 + SECOND_MS) + ':3' }, new Set<String>{ texts[1], texts[2] }, 'Both tied entries keep their items');
  }

  private static String logOf(final List<Long> offsetsMs, final List<Integer> items) {
    final List<String> texts = new List<String>();
    for (Integer i = 0; i < offsetsMs.size(); i++) {
      texts.add((T0 + offsetsMs[i]) + ':' + items[i] + ';');
    }
    return String.join(texts, '');
  }
}
