# Data.IntMap

Maps from Int keys, as containers' Data.IntMap: a Data.Map whose keys
are Ints, with all its functions. Import it qualified: import qualified
Data.IntMap as IntMap.

Its source is [`lib/Data/IntMap.hgo`](../../lib/Data/IntMap.hgo).

```haskell
type IntMap v = Map Int v
```

```haskell
type Key = Int
```

## Re-exported

- From [Data.Map](Data.Map.md): `(!?)`, `(\\)`, `adjust`, `adjustWithKey`, `alter`, `alterF`, `assocs`, `delete`, `deleteMax`, `deleteMin`, `difference`, `differenceWith`, `disjoint`, `dropWhileAntitone`, `elems`, `empty`, `filter`, `filterWithKey`, `findWithDefault`, `foldMapWithKey`, `foldl`, `foldl'`, `foldlWithKey`, `foldlWithKey'`, `foldr`, `foldr'`, `foldrWithKey`, `foldrWithKey'`, `fromAscList`, `fromAscListWith`, `fromDescList`, `fromDistinctAscList`, `fromList`, `fromListWith`, `fromListWithKey`, `fromSet`, `insert`, `insertLookupWithKey`, `insertWith`, `insertWithKey`, `intersection`, `intersectionWith`, `intersectionWithKey`, `isSubmapOf`, `isSubmapOfBy`, `keys`, `keysSet`, `lookup`, `lookupGE`, `lookupGT`, `lookupIndex`, `lookupLE`, `lookupLT`, `lookupMax`, `lookupMin`, `map`, `mapAccum`, `mapAccumWithKey`, `mapEither`, `mapEitherWithKey`, `mapKeys`, `mapKeysMonotonic`, `mapKeysWith`, `mapMaybe`, `mapMaybeWithKey`, `mapWithKey`, `maxView`, `maxViewWithKey`, `member`, `minView`, `minViewWithKey`, `notMember`, `null`, `partition`, `partitionWithKey`, `restrictKeys`, `singleton`, `size`, `spanAntitone`, `split`, `splitLookup`, `takeWhileAntitone`, `toAscList`, `toDescList`, `toList`, `traverseWithKey`, `union`, `unionWith`, `unionWithKey`, `unions`, `unionsWith`, `update`, `updateWithKey`, `valid`, `withoutKeys`, `Map`.
