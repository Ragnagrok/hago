{-# LANGUAGE LambdaCase #-}

-- | What an editor asks of a source that hago knows without checking it.
module Hago.Look (Outline (..), outline) where

import Data.List (isPrefixOf)
import Hago.Doc (Kind (..), declared)
import Hago.Lexer
import Hago.Syntax (Name)

-- | A declaration at the top of a module: its name, what it is, and its
-- first and last lines, from 1.
data Outline = Outline {olName :: Name, olKind :: Kind, olLines :: (Int, Int)}

-- | The declarations of a module, in order, each name once.
outline :: String -> [Outline]
outline src = either (const []) (joined . concatMap named . starts) (lexer src)
  where
    -- one starts in the first column
    starts = \case
      [] -> []
      t : rest -> let (body, more) = break ((== 1) . tokCol) rest in (t : body) : starts more
    named ts@(t : _) = case declared (map tokVal ts) of
      (KOther, _) -> case map tokVal ts of
        TKey "instance" : _ -> [Outline (instanceName ts) KOther (tokLine t, lastLine ts)]
        _ -> []
      (kind, names) -> [Outline n kind (tokLine t, lastLine ts) | n <- names]
    named [] = []
    lastLine = maximum . map tokLine
    instanceName ts = unwords ("instance" : [c | TConId c <- takeWhile (/= TKey "where") (afterContext (map tokVal ts))])
    afterContext ts = if TKey "=>" `elem` takeWhile (/= TKey "where") ts then drop 1 (dropWhile (/= TKey "=>") ts) else ts
    -- a signature with the definition and the clauses after it
    joined = \case
      a : b : rest | olName a == olName b, olKind a == olKind b, not ("instance" `isPrefixOf` olName a) ->
        joined (a {olLines = (fst (olLines a), snd (olLines b))} : rest)
      a : rest -> a : joined rest
      [] -> []
