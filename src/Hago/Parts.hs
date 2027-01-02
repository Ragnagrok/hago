{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

-- | The Go of a program as several packages, for go to compile side by side,
-- and again only those that changed: a program of ten thousand lines is
-- compiled in ten seconds as one, and a module of it in one or two.
--
-- Go compiles again whatever imports a package that changed, even if all
-- that did is the place of a line in it, so a package for each module that
-- imported those of others would save little. Here none imports another. The
-- runtime and the types are a package, rt, which all of them import. The
-- definitions of a module are another, and one that it uses of somewhere
-- else is only declared in it, with a @//go:linkname@ that tells the linker
-- where it is, as Go's own library does with what its runtime has. A
-- generic function, which the linker knows nothing of, is copied into each
-- package that uses it. A module of a thousand lines is several packages.
--
-- What is lost is that Go copies no function of one package into another:
-- it is how a program is built to be run now, and not to be kept.
module Hago.Parts (Pieces (..), Definition (..), Decl (dcName), declOf, worthParts, partsOf, partsDirectory) where

import qualified Data.ByteString.Char8 as B
import qualified Data.ByteString.Builder as BB
import qualified Data.ByteString.Lazy as BL
import qualified Data.ByteString.Unsafe as BU
import Data.Char (isAsciiLower, isDigit, toLower)
import Data.Graph (flattenSCC, stronglyConnComp)
import Data.List (isPrefixOf, nub, sortOn)
import qualified Data.Map.Strict as M
import qualified Data.Set as S
import System.FilePath (takeBaseName)
import Hago.Parallel (sideBySide)

-- | What the Go of a program is made of.
data Pieces = Pieces
  { piImports :: [String]             -- ^ its import lines
  , piProfiled :: Bool                -- ^ whether it takes a profile of itself
  , piShared :: [String]              -- ^ the runtime and the types, a declaration or more each
  , piDefinitions :: [Definition]     -- ^ in the order in which they start
  , piStarts :: [(B.ByteString, B.ByteString)] -- ^ what sets the values, in order, with the name of each
  , piMain :: B.ByteString            -- ^ main, and what it hoisted
  , piReserved :: [String]            -- ^ Go's own words and names
  }

data Definition = Definition
  { dfFile :: Maybe FilePath          -- ^ the source it comes from
  , dfDecls :: [Decl]
  , dfText :: B.ByteString            -- ^ its declarations, with the places of their lines
  }

-- | A function or a variable: its name, whether it is generic, and what
-- declares it without its body.
data Decl = Decl { dcName :: B.ByteString, dcGeneric :: Bool, dcHead :: B.ByteString }

-- | A declaration of the text of one, whose first line is all but the body.
declOf :: B.ByteString -> Decl
declOf text = Decl name (B.take 1 rest == "[") (if kind == "func" then B.dropEnd 2 l else l)
  where
    l = B.takeWhile (/= '\n') text
    (kind, afterKind) = B.break (== ' ') l
    (name, rest) = B.break (`elem` ("[( " :: String)) (B.drop 1 afterKind)

utf8 :: String -> B.ByteString
utf8 = BL.toStrict . BB.toLazyByteString . BB.stringUtf8

-- | Whether it is worth it for a program: one whose Go is half a megabyte
-- without the runtime. A smaller one is compiled in half a second as one,
-- and runs faster. And not one that takes a profile, for which its
-- functions need the names they have when it is built to be kept.
worthParts :: Pieces -> Bool
worthParts ps = not (piProfiled ps) && sum (map (B.length . dfText) (piDefinitions ps)) > 500000

-- | The directory of the packages, in the module they are of.
partsDirectory :: String
partsDirectory = "hago-parts"

-- | The files of the packages, by their paths in a directory whose import
-- path is given, a part cut in several where it is over a size. The main
-- package is the one in main.
partsOf :: Int -> String -> Pieces -> [(FilePath, B.ByteString)]
partsOf pieceSize prefix ps =
  ("rt/rt.go", B.concat ("package rt\nimport (\n" : importsIn (S.unions (map snd shared)) ++ [")\n"] ++ [t <> "\n" | (t, _) <- shared]))
    : ("main/main.go", package "main" (map (\h -> "_ \"" <> path h <> "\"\n") (M.keys homes)) mainText)
    : sideBySide [part h ds | (h, ds) <- M.toList homes]
  where
    path h = utf8 prefix <> "/" <> h
    shared = sideBySide [whole (exported True (direct d) (utf8 d)) | d <- piShared ps]
    importsIn ws = [i <> "\n" | (n, i) <- M.toList imports, S.member n ws]
    reserved = S.fromList (map utf8 (piReserved ps))
    -- each import line, by the name its package has
    imports = M.fromList [(utf8 (importName i), utf8 i) | i <- piImports ps]
    importName i = case words i of
      [name, _] -> name
      _ -> reverse (takeWhile (`notElem` ("/\"" :: String)) (drop 1 (reverse (filter (/= ' ') i))))

    -- the part each definition is in: that of its module; one of the
    -- library that a single module uses, as what was made of a function for
    -- its types, is in another of that module's: a change there that needs
    -- something else of the library is of those two parts, and most, which
    -- do not, are of the module's own, often a tenth of both
    numbered = M.fromList (zip [0 :: Int ..] (piDefinitions ps))
    declared = M.fromList [(dcName d, (i, d)) | (i, df) <- M.toList numbered, d <- dfDecls df]
    scanned = M.fromDistinctAscList (zip [0 ..] (sideBySide [whole (exported False M.empty (dfText df)) | df <- piDefinitions ps]))
    whole (t, ws) = t `seq` S.size ws `seq` (t, ws)
    starts = [(M.findWithDefault 0 n byName, exported False M.empty t) | (n, t) <- piStarts ps]
    byName = M.map fst declared
    startWords = M.fromListWith S.union [(i, ws) | (i, (_, ws)) <- starts]
    usesOf i = S.delete i (S.fromList [j | w <- S.toList (S.union (snd (scanned M.! i)) (M.findWithDefault S.empty i startWords)), Just j <- [M.lookup w byName]])
    uses = M.fromDistinctAscList [(i, usesOf i) | i <- M.keys numbered]
    users = M.fromListWith S.union [(j, S.singleton i) | (i, js) <- M.toList uses, j <- S.toList js]
    homeOf = M.fromList (concat [cut h 1 0 is | (h, is) <- M.toList (M.fromListWith (flip (++)) [(h, [i]) | (i, h) <- M.toAscList (M.mapWithKey home numbered)])])
    -- a big part is several, each of definitions that come one after the
    -- other: a change compiles one again, and they are compiled side by side.
    -- Where one ends depends on the name that comes next and not only on
    -- the size, so that when one grows the others stay as they were
    cut _ _ _ [] = []
    cut h k size (i : is)
      | size > pieceSize, startsPiece i = cut h (k + 1) 0 (i : is)
      | otherwise = (i, if k == (1 :: Int) then h else B.take 1 h <> utf8 (show k) <> B.drop 1 h) : cut h k (size + B.length (dfText (numbered M.! i))) is
    startsPiece i = case dfDecls (numbered M.! i) of
      d : _ -> B.foldl' (\n c -> (n * 31 + fromEnum c) `mod` 65521) 7 (dcName d) `mod` 4 == 0
      [] -> False
    home i df = case dfFile df of
      Just f | not (ofLibrary f) -> fileNames M.! f
      other | Just (Just h) <- M.lookup i leadTo -> "l" <> B.drop 1 h
            | otherwise -> maybe "generated" (fileNames M.!) other
    ofLibrary = isPrefixOf "<hago>/"
    -- the part whose definitions lead to each one of the library, if it is
    -- just one: users come first, and those that use each other are as one
    leadTo = foldl' reached M.empty (reverse (stronglyConnComp [(i, i, S.toList js) | (i, js) <- M.toList uses]))
    reached found scc =
      let is = flattenSCC scc
          parts = [h | i <- is, u <- S.toList (M.findWithDefault S.empty i users), h <- case dfFile (numbered M.! u) of
                      Just f | not (ofLibrary f) -> [Just (fileNames M.! f)]
                      _ -> maybe [] pure (M.lookup u found)]
       in case nub parts of
            [] -> found
            [h] -> foldr (`M.insert` h) found is
            _ -> foldr (`M.insert` Nothing) found is
    fileNames = M.fromList (concat [zipWith (\f k -> (f, utf8 (packageName base ++ (if k == (1 :: Int) then "" else "_" ++ show k)))) fs [1 ..] | (base, fs) <- M.toList byBase])
    -- without capitals, as go refuses two that differ only in them
    byBase = M.fromListWith (flip (++)) [(map toLower (takeBaseName f), [f]) | f <- S.toAscList (S.fromList [f | df <- piDefinitions ps, Just f <- [dfFile df]])]
    packageName base = "p_" ++ map (\c -> if isAsciiLower c || isDigit c then c else '_') base

    homes = M.fromListWith (flip (++)) [(h, [i]) | (i, h) <- M.toAscList homeOf]
    -- the values are set in the order of the whole program, by main: those
    -- of a part that come one after the other, by a function of its
    segments = number M.empty (grouped [(homeOf M.! i, t) | (i, t) <- starts])
    grouped = \case
      [] -> []
      (h, t) : more -> let (same, rest) = span ((== h) . fst) more in (h, t : map snd same) : grouped rest
    number _ [] = []
    number seen ((h, ts) : more) =
      let k = M.findWithDefault (1 :: Int) h seen
       in (h, "Xstart_" <> h <> "_" <> utf8 (show k), ts) : number (M.insert h (k + 1) seen) more
    mainText =
      let (t, ws) = exported False M.empty (piMain ps)
       in ( t <> "func init() {\ndefer Xrt_failed()\n" <> B.concat [n <> "()\n" | (_, n, _) <- segments] <> "}\n"
              <> B.concat [linked n (path h) <> "func " <> n <> "()\n" | (h, n, _) <- segments]
          , ws )

    part h is =
      let own = [(t, ws) | i <- is, not (generic i), let (t, ws) = scanned M.! i]
          begun = [("func " <> n <> "() {\n" <> B.concat (map fst ts) <> "}\n", S.unions (map snd ts)) | (h', n, ts) <- segments, h' == h]
          text = package h [] (B.concat (map fst (own ++ begun)), S.unions (map snd (own ++ begun)))
       in text `seq` (B.unpack h ++ "/part.go", text)
    generic i = any dcGeneric (dfDecls (numbered M.! i))

    -- a package's text, with what it uses of the others declared
    package h extra (text, ws0) =
      let (copies, linkedTo, ws) = reach S.empty [] M.empty ws0 (S.toList ws0)
          reach seen gs ls ws' = \case
            [] -> (gs, ls, ws')
            w : more | S.member w seen -> reach seen gs ls ws' more
                     | otherwise -> case M.lookup w declared of
              Just (i, d)
                | generic i -> let (t, more') = scanned M.! i in
                    reach (S.union (S.fromList (map dcName (dfDecls (numbered M.! i)))) seen) ((i, t) : gs) ls (S.union more' ws') (S.toList more' ++ more)
                | homeOf M.! i /= h -> reach (S.insert w seen) gs (M.insert w (i, d) ls) ws' more
              _ -> reach (S.insert w seen) gs ls ws' more
          links = [ linked name (path (homeOf M.! i)) <> fst (exported False M.empty (dcHead d)) <> "\n"
                  | (w, (i, d)) <- M.toList linkedTo, let name = fst (exported False M.empty w) ]
          linkWords = S.unions [snd (exported False M.empty (dcHead d)) | (_, d) <- M.elems linkedTo]
       in B.concat $
            ["package ", h, "\nimport (\n"] ++ extra
              ++ importsIn (S.union ws linkWords)
              ++ [". \"", path "rt", "\"\n_ \"unsafe\"\n)\nvar _ = Xrt_failed\n", text]
              ++ map snd (sortOn fst copies) ++ links
    linked name at = "//go:linkname " <> name <> " " <> at <> "." <> name <> "\n"

    -- a type that is an alias, as List, is what it is an alias of inside
    -- another type: importing one that comes back to itself through a
    -- generic alias, Go 1.27's compiler waits for itself for ever
    direct d
      | "type " `isPrefixOf` d, any (`B.isInfixOf` utf8 (takeWhile (/= '\n') d)) [" struct{", " interface{"] = aliases
      | otherwise = M.empty
    aliases = M.fromList (("List", "*Cons") : [ (name, B.takeWhile (/= '[') to) | d <- piShared ps, "type " `isPrefixOf` d
      , let l = utf8 (takeWhile (/= '\n') d), (before, to0) <- [B.breakSubstring "] = *" l], not (B.null to0)
      , let { name = B.takeWhile (/= '[') (B.drop 5 before); to = B.drop 4 to0 } ])

    -- A text with an X before each of its names that starts in lower
    -- case, so that another package can use it: all, whatever they name, as
    -- then it is the same one everywhere. And those of its words that are
    -- a definition or a package.
    exported :: Bool -> M.Map B.ByteString B.ByteString -> B.ByteString -> (B.ByteString, S.Set B.ByteString)
    exported inRuntime instead s = go 0 0 [] S.empty
      where
        n = B.length s
        at = BU.unsafeIndex s
        slice i j = BU.unsafeTake (j - i) (BU.unsafeDrop i s)
        -- what is from i on has not been given yet
        go i j out ws
          | j >= n = (B.concat (reverse (slice i n : out)), ws)
          | otherwise = case at j of
              c | letter c ->
                    let k = wordEnd j
                        w = slice j k
                        ws' = if M.member w declared || M.member w imports then S.insert w ws else ws
                     in case M.lookup w instead of
                          Just w' -> go k k (w' : slice i j : out) ws'
                          Nothing
                            | c >= 97 && c <= 122 && not (S.member w reserved || M.member w imports) -> go j k ("X" : slice i j : out) ws'
                            | otherwise -> go i k out ws'
                | c >= 48 && c <= 57 -> go i (wordEnd j) out ws
              -- a name of the runtime's, which it looks for on the stack
              34 | inRuntime, "\"rt_" `B.isPrefixOf` slice j n -> go (j + 1) (quoted 34 (j + 1)) ("X" : slice i (j + 1) : out) ws
                 | otherwise -> go i (quoted 34 (j + 1)) out ws
              39 -> go i (quoted 39 (j + 1)) out ws
              96 -> go i (j + 2 + B.length (B.takeWhile (/= '`') (slice (j + 1) n))) out ws
              47 | "//go:linkname " `B.isPrefixOf` slice j n -> go (j + 14) (lineEnd j) ("X" : slice i (j + 14) : out) ws
                 | "//" `B.isPrefixOf` slice j n -> go i (lineEnd j) out ws
                 | "/*" `B.isPrefixOf` slice j n -> go i (j + 2 + B.length (fst (B.breakSubstring "*/" (slice (j + 2) n)))) out ws
              _ -> go i (j + 1) out ws
        letter c = c >= 97 && c <= 122 || c >= 65 && c <= 90 || c == 95 || c >= 128
        wordEnd j
          | j < n, letter (at j) || at j >= 48 && at j <= 57 = wordEnd (j + 1)
          | otherwise = j
        lineEnd j = j + B.length (B.takeWhile (/= '\n') (slice j n))
        quoted q j
          | j >= n = n
          | at j == 92 = quoted q (j + 2)
          | at j == q = j + 1
          | otherwise = quoted q (j + 1)
