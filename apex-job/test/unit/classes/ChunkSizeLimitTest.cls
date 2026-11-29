@IsTest
private class ChunkSizeLimitTest {
  @IsTest
  private static void givenNullLimit_whenCap_thenChunkUnchanged() {
    // Arrange
    final ChunkSizeLimit sut = new ChunkSizeLimit(null);

    // Act
    final Decimal result = sut.cap(12);

    // Assert
    Assert.areEqual(12, result, 'Should return the expected chunk size');
  }

  @IsTest
  private static void givenZeroLimit_whenCap_thenChunkUnchanged() {
    // Arrange
    final ChunkSizeLimit sut = new ChunkSizeLimit(0);

    // Act
    final Decimal result = sut.cap(12);

    // Assert
    Assert.areEqual(12, result, 'Should return the expected chunk size');
  }

  @IsTest
  private static void givenNegativeLimit_whenCap_thenChunkUnchanged() {
    // Arrange
    final ChunkSizeLimit sut = new ChunkSizeLimit(-5);

    // Act
    final Decimal result = sut.cap(12);

    // Assert
    Assert.areEqual(12, result, 'Should return the expected chunk size');
  }

  @IsTest
  private static void givenLimitBelowChunk_whenCap_thenCappedToLimit() {
    // Arrange
    final ChunkSizeLimit sut = new ChunkSizeLimit(1);

    // Act
    final Decimal result = sut.cap(12);

    // Assert
    Assert.areEqual(1, result, 'Should return the expected chunk size');
  }

  @IsTest
  private static void givenLimitAboveChunk_whenCap_thenChunkUnchanged() {
    // Arrange
    final ChunkSizeLimit sut = new ChunkSizeLimit(50);

    // Act
    final Decimal result = sut.cap(12);

    // Assert
    Assert.areEqual(12, result, 'Should return the expected chunk size');
  }
}
