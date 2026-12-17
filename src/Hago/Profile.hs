{-# LANGUAGE OverloadedStrings #-}

-- | The profile Go optimises a program for, made without running it: every
-- call from one of the program's functions to another, all of them as hot
-- as any other.
--
-- Go copies a function into its callers when it is small, by a measure that
-- suits Go written by hand: what hago makes of a function with a few cases
-- is over it. A call that a profile says is hot may be of a function of
-- twenty-five times the size, which is the whole use that is made of the
-- profile here.
--
-- The form is the one Go's own tools keep a profile in (go tool preprofile),
-- which its compiler reads: a caller, a function it calls, and how many
-- lines after the caller's first the call is, with a weight. The lines are
-- those of the directives, and so of the .hgo files. Go matches a call by
-- its caller and its line, in the caller or in what was copied into it; so
-- a function is given the calls of those it calls too, at the lines they
-- have from its own start.
module Hago.Profile (callProfile) where

import qualified Data.ByteString.Char8 as B
import Data.Char (isAlphaNum, isDigit)
import qualified Data.Map.Strict as M
import qualified Data.Set as S

-- | A function of the Go: the line it starts at, and what it calls, with
-- the line of each call.
data Fn = Fn Int (S.Set (B.ByteString, Int))

-- | The profile of a program, from its Go. Left out are the runtime, which
-- is written by hand, the functions with type parameters, whose copies Go
-- names by itself, and init, which runs once.
callProfile :: B.ByteString -> B.ByteString
callProfile go = B.unlines ("GO PREPROFILE V1" : concatMap edges (M.toList fns))
  where
    fns = functions go
    edges (f, Fn start calls)
      | f == "init" = []
      | otherwise =
          [ B.intercalate "\n" ["main." <> f, "main." <> g, B.pack (show (l - start)) <> " 100"]
          | (g, l) <- S.toList (S.unions (known calls : [known cs | g <- callees calls, Just (Fn _ cs) <- [M.lookup g fns]])) ]
    known = S.filter ((`M.member` fns) . fst)
    callees = S.toList . S.map fst

-- | Where the reading of the Go is: the line, by the directives, and the
-- function it is in, if it is one to keep.
data At = At !Int !(Maybe (B.ByteString, Int, [(B.ByteString, Int)])) !(M.Map B.ByteString Fn)

functions :: B.ByteString -> M.Map B.ByteString Fn
functions go = finish (foldl step (At 1 Nothing M.empty) (B.lines go))
  where
    finish (At _ cur done) = maybe done (\(f, start, calls) -> M.insert f (Fn start (S.fromList calls)) done) cur
    step at@(At l0 cur done) text
      -- a declaration: after func, a literal has its parameters, and a
      -- method what it is of
      | Just decl <- B.stripPrefix "func " rest =
          let (name, after) = B.span inName decl
              keep = not (B.null name) && B.isPrefixOf "(" after && not ("rt_" `B.isPrefixOf` name)
           in At (l + 1) (if keep then Just (name, l, callsIn l after) else Nothing) (finish at)
      | Just (f, start, calls) <- cur = At (l + 1) (Just (f, start, callsIn l rest ++ calls)) done
      | otherwise = At (l + 1) Nothing done
      where
        (l, rest) = directives l0 (B.dropWhile blank text)
    blank c = c == ' ' || c == '\t'
    -- /*line FILE:LINE:1*/, the line of what is after it
    directives l text = case B.stripPrefix "/*line " text of
      Just more | (place, after) <- B.breakSubstring "*/" more
                , (_, digits) <- B.spanEnd isDigit (B.dropEnd 1 (B.dropWhileEnd isDigit place))
                , Just (n, _) <- B.readInt digits ->
        directives n (B.dropWhile blank (B.drop 2 after))
      _ -> (l, text)

-- | The names that are followed by a parenthesis, but for a package's and a
-- value's, which have a dot before.
callsIn :: Int -> B.ByteString -> [(B.ByteString, Int)]
callsIn l text = case B.elemIndex '(' text of
  Nothing -> []
  Just i ->
    let (before, after) = B.splitAt i text
        (more, name) = B.spanEnd inName before
        rest = callsIn l (B.drop 1 after)
     in if B.null name || "." `B.isSuffixOf` more || "rt_" `B.isPrefixOf` name then rest else (name, l) : rest

inName :: Char -> Bool
inName c = isAlphaNum c || c == '_' || c >= '\x80'
