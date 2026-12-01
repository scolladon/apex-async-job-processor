@IsTest
private class SlidingRateWindowCoalesceTest {
  private static final Integer MAX_ITEMS = 10;
  private static final Integer FIELD_LENGTH = 131072;
  private static final Integer ENTRY_LENGTH = 16;
  private static final Integer FULL_ENTRIES = FIELD_LENGTH / ENTRY_LENGTH;
  private static final Long SECOND_MS = 1000L;
  private static final Long T0 = 1764240000000L;
  private static final Integer OLDEST_ITEMS = 10;

  @IsTest
  static void givenEmptyLog_whenSerialize_thenEmpty() {
    // Arrange
    final SlidingRateWindow sut = SlidingRateWindow.parse(MAX_ITEMS, null);

    // Act
    final String result = sut.serialize();

    // Assert
    Assert.areEqual('', result, 'An empty window serializes to an empty log');
  }

  @IsTest
  static void givenLogOfExactlyFieldLength_whenSerialize_thenUnchanged() {
    // Arrange
    final String log = logOf(FULL_ENTRIES, 1);
    final SlidingRateWindow sut = SlidingRateWindow.parse(MAX_ITEMS, log);

    // Act
    final String result = sut.serialize();

    // Assert
    Assert.areEqual(FIELD_LENGTH, result.length(), 'A log that fits the field exactly is kept');
    Assert.areEqual(log, result, 'No entry is merged');
  }

  @IsTest
  static void givenLogOneCharOverFieldLength_whenSerialize_thenOldestMergedOnce() {
    // Arrange
    final SlidingRateWindow sut = SlidingRateWindow.parse(MAX_ITEMS, logOf(FULL_ENTRIES, OLDEST_ITEMS));

    // Act
    final String result = sut.serialize();

    // Assert
    Assert.areEqual(FIELD_LENGTH + 1 - ENTRY_LENGTH, result.length(), 'One merge saves 16 chars');
    Assert.areEqual((T0 + SECOND_MS) + ':11', result.substringBefore(';'), 'The two oldest entries are merged at the later end');
  }

  @IsTest
  static void givenLogSixteenOverFieldLength_whenSerialize_thenExactlyFieldLength() {
    // Arrange
    final SlidingRateWindow sut = SlidingRateWindow.parse(MAX_ITEMS, logOf(FULL_ENTRIES + 1, 1));

    // Act
    final String result = sut.serialize();

    // Assert
    Assert.areEqual(FIELD_LENGTH, result.length(), 'A single merge brings the log to the field length');
    Assert.areEqual((T0 + SECOND_MS) + ':2', result.substringBefore(';'), 'Only the two oldest entries are merged');
  }

  @IsTest
  static void givenLogSeventeenOverFieldLength_whenSerialize_thenMergedTwice() {
    // Arrange
    final SlidingRateWindow sut = SlidingRateWindow.parse(MAX_ITEMS, logOf(FULL_ENTRIES + 1, OLDEST_ITEMS));

    // Act
    final String result = sut.serialize();

    // Assert
    Assert.areEqual(FIELD_LENGTH + 1 - ENTRY_LENGTH, result.length(), 'Two merges are needed to fit the field');
    Assert.areEqual((T0 + 2 * SECOND_MS) + ':12', result.substringBefore(';'), 'The three oldest entries are merged at the latest end');
    Assert.areEqual(OLDEST_ITEMS + FULL_ENTRIES, SlidingRateWindow.parse(MAX_ITEMS, result).itemCount(), 'Merging keeps every item');
  }

  private static String logOf(final Integer entryCount, final Integer oldestItems) {
    final List<String> texts = new List<String>();
    for (Integer i = 0; i < entryCount; i++) {
      final Integer items = i == 0 ? oldestItems : 1;
      texts.add((T0 + i * SECOND_MS) + ':' + items + ';');
    }
    return String.join(texts, '');
  }
}
