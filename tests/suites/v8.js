assertOptimized = assertUnoptimized = assertMaglevved = assertTurboFanned = assertInterpreted = assertBaseline = () => {};
isNeverOptimizeLiteMode = isNeverOptimize = isAlwaysOptimize = isInterpreted = isBaseline = isUnoptimized = isOptimized = isMaglevved = isTurboFanned = () => false;
isInterpreted = () => true;
{
  const check = assertException;
  assertException = (error, type) => type === undefined ? undefined : check(error, type);
}
