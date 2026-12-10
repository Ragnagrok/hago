-- | Random programs against Hago. Each is well typed and ends, so hago must
-- compile it, Go must accept what it makes, and it must run without failing.
-- Compiled without optimising (HAGO_OPTIMISE=0), it must print the same, or
-- fail: optimising may leave out a computation that fails, or a stack that
-- overflows, but never changes a value or adds a failure. And GHC must print
-- the same (Hago's strictness only matters when a program fails or does not
-- end, which these do not).
--
-- Then, for each program GHC accepts, mutants (see Mutate): what GHC
-- rejects as ill typed, hago must reject too.
--
--   hago-fuzz HAGO OUT FROM COUNT JOBS
--
-- A failure is shrunk and written to OUT, one for each kind of message.
module Main (main) where

import Control.Concurrent
import Control.Exception (SomeException, try)
import Control.Monad
import Data.Char (isAlpha, isDigit)
import Data.List
import qualified Data.Map as M
import Gen
import Mutate
import Shrink
import System.Directory
import System.Environment
import System.Exit
import System.FilePath
import System.IO
import System.Process
import Types

-- | How a program did: fine, not counted (and why), or failed, with the kind
-- of failure and its output.
data Verdict = Fine | Skip String | Bad String String

main :: IO ()
main = do
  hSetBuffering stdout LineBuffering
  [hago, out, from, count, jobs] <- getArgs
  createDirectoryIfMissing True out
  next <- newMVar (read from)
  found <- newMVar M.empty
  skips <- newMVar M.empty
  done <- newEmptyMVar
  let end = read from + read count :: Int
      tally v k = modifyMVar_ v (pure . M.insertWith (+) k (1 :: Int))
      work dir = do
        seed <- modifyMVar next (\n -> pure (n + 1, n))
        when (seed < end) $ do
          let p = program seed
              mutantsOf s q = do
                rs <- mapM (\(k, m) -> (,) k <$> judgeMutant hago dir m) (zip [1 :: Int ..] (mutants s 3 q))
                forM_ rs (\(_, r) -> tally skips (either id (const "mutants accepted (not rejected by GHC)") r))
                case [(k, why) | (k, Right (Just why)) <- rs] of
                  (k, why) : _ -> do
                    writeFile (out </> ("accepts-" ++ show s ++ "-" ++ show k ++ ".hgo"))
                      (unlines (map ("-- " ++) (("seed " ++ show s ++ ", mutant " ++ show k) : take 12 (lines why))) ++ showProgram (mutants s 3 q !! (k - 1)))
                    pure (Bad "accepts what GHC rejects as ill typed" why)
                  [] -> pure Fine
          v0 <- judge hago dir p
          v <- case v0 of
            Fine -> mutantsOf seed p
            _ -> pure v0
          case v of
            Fine -> tally skips "fine"
            Skip why -> tally skips why
            Bad kind _ -> do
              new <- modifyMVar found (\m -> pure (M.insertWith (+) kind (1 :: Int) m, M.notMember kind m))
              when new $ do
                (q, text) <- shrink hago dir kind 1500 p
                let file = out </> takeWhile (/= ':') kind ++ "-" ++ show seed ++ ".hgo"
                writeFile file (unlines (map ("-- " ++) (("seed " ++ show seed) : take 12 (lines text))) ++ showProgram q)
                putStrLn (file ++ ": " ++ take 150 kind)
          work dir
  forM_ [1 .. read jobs :: Int] $ \j -> forkIO $ do
    let dir = out </> ("job" ++ show j)
    createDirectoryIfMissing True dir
    r <- try (work dir)
    either (\e -> hPutStrLn stderr ("fuzz: " ++ show (e :: SomeException))) pure r
    removePathForcibly dir
    putMVar done ()
  replicateM_ (read jobs) (takeMVar done)
  s <- readMVar skips
  f <- readMVar found
  forM_ (M.toList s) $ \(k, n) -> putStrLn (show n ++ " " ++ k)
  forM_ (sortOn (negate . snd) (M.toList f)) $ \(k, n) -> putStrLn (show n ++ " FAILED " ++ take 170 k)
  unless (M.null f) exitFailure

judge :: FilePath -> FilePath -> [D] -> IO Verdict
judge hago dir p = do
  let src = dir </> "main.hgo"
      go = dir </> "main.go"
  writeFile src (showProgram p)
  (c1, t1) <- run 20 dir hago ["build", src, "-o", go]
  case c1 of
    ExitFailure 124 -> pure (Bad "hang: hago does not end" t1)
    ExitFailure _
      | any (`isInfixOf` t1) ["Uncaught exception", "CallStack", "internal error"] -> pure (Bad ("crash:" ++ kindOf (dropWhile null (drop 1 (lines t1)))) t1)
      | "ambiguous" `isInfixOf` t1 -> pure (Skip "ambiguous")
      | otherwise -> pure (Bad ("rejected:" ++ kindOf (lines t1)) t1)
    ExitSuccess -> do
      (c2, t2) <- run 60 dir "go" ["build", "-o", dir </> "prog", go]
      case c2 of
        ExitFailure 124 -> pure (Skip "go build is slow")
        ExitFailure _ -> pure (Bad ("badgo:" ++ kindOf (drop 1 (lines t2))) t2)
        ExitSuccess -> do
          (c3, t3) <- run 5 dir (dir </> "prog") []
          case c3 of
            ExitSuccess -> unoptimised t3
            ExitFailure 124 -> pure (Skip "runs too long")
            _ | any (`isInfixOf` t3) ["stack exceeds", "out of memory"] -> pure (Skip "runs out of stack")
            _ -> pure (Bad ("failed:" ++ kindOf (filter ("error" `isInfixOf`) (lines t3) ++ lines t3)) t3)
  where
    -- the same program without optimising, against what it printed
    unoptimised printed = do
      let go0 = dir </> "main0.go"
      (c1, t1) <- run 20 dir "env" ["HAGO_OPTIMISE=0", hago, "build", dir </> "main.hgo", "-o", go0]
      case c1 of
        ExitFailure _ -> pure (Bad ("O0 crash:" ++ kindOf (dropWhile null (drop 1 (lines t1)))) t1)
        ExitSuccess -> do
          (c2, t2) <- run 60 dir "go" ["build", "-o", dir </> "prog0", go0]
          case c2 of
            ExitFailure 124 -> pure (Skip "go build is slow")
            ExitFailure _ -> pure (Bad ("O0 badgo:" ++ kindOf (drop 1 (lines t2))) t2)
            ExitSuccess -> do
              (c3, t3) <- run 10 dir (dir </> "prog0") []
              case c3 of
                ExitSuccess
                  | t3 == printed -> withGhc printed
                  | otherwise -> pure (Bad "O0 differs" (difference printed t3))
                _ -> pure (Skip "fails only without optimising")
    -- the same program in GHC, against what it printed
    withGhc printed = do
      writeFile (dir </> "Main.hs") (haskell (showProgram p))
      (c1, t1) <- run 60 dir "ghc" ["-O0", "-v0", "-outputdir", dir </> "ghc", "-o", dir </> "progh", dir </> "Main.hs"]
      case c1 of
        ExitFailure _ -> pure (Skip ("ghc rejects:" ++ kindOf (drop 1 (filter (not . null) (lines t1)))))
        ExitSuccess -> do
          (c2, t2) <- run 10 dir (dir </> "progh") []
          pure $ case c2 of
            ExitSuccess
              | normal t2 == normal printed || bare t2 == bare printed -> Fine
              | otherwise -> Bad "GHC differs" (difference printed t2)
            _ -> Bad "fails in GHC" t2
    difference a b = case [(i, x, y) | (i, x, y) <- zip3 [1 :: Int ..] (lines a ++ repeat "<nothing>") (lines b ++ repeat "<nothing>"), x /= y] of
      (i, x, y) : _ -> "line " ++ show i ++ ":\n  " ++ x ++ "\n  " ++ y
      [] -> ""

run :: Int -> FilePath -> FilePath -> [String] -> IO (ExitCode, String)
run secs dir cmd as = do
  let file = dir </> "log"
  h <- openFile file WriteMode
  (_, _, _, ph) <- createProcess (proc "timeout" (show secs : cmd : as)) {std_out = UseHandle h, std_err = UseHandle h, std_in = NoStream}
  c <- waitForProcess ph
  t <- readFile' file
  pure (c, take 20000 t)

-- | A message without the places, the numbers and the program's own names.
kindOf :: [String] -> String
kindOf ls = case ls of
  l : _ -> take 160 (unwords (map word (words (place l))))
  [] -> ""
  where
    place l = let r = dropWhile (not . isPrefixOf ": ") (tails l) in case r of { x : _ | length x > 2 -> drop 1 x; _ -> l }
    word w
      | any isDigit w = filter (\c -> not (isAlpha c) && not (isDigit c)) (take 1 w) ++ "#"
      | otherwise = w

shrink :: FilePath -> FilePath -> String -> Int -> [D] -> IO ([D], String)
shrink hago dir kind budget p0 = do
  v <- judge hago dir p0
  go budget p0 (case v of { Bad _ t -> t; _ -> "" })
  where
    -- from where the last one worked on, and from the start again until
    -- nothing does
    go n p text = from 0 False n p text
    from i again n p text = case drop i (smaller p) of
      _ | n <= 0 -> pure (p, text)
      [] | again -> from 0 False n p text
         | otherwise -> pure (p, text)
      q : _ -> do
        v <- judge hago dir q
        case v of
          Bad kind' t | kind' == kind -> from i True (n - 1) q t
          _ -> from (i + 1 :: Int) again (n - 1) p text

-- | The text without what [Char] and String are written with, for a [Char]
-- shown inside a string (show (show ['a'])).
bare :: String -> String
bare = filter (`notElem` "\"\\'[],")

-- | A [Char] is a list in Hago, shown as one (['a','b']), and a String in
-- GHC ("ab"); "" and [] are the same.
normal :: String -> String
normal s = case s of
  '[' : '\'' : _ | Just (cs, rest) <- chars (drop 1 s) -> "\"" ++ cs ++ "\"" ++ normal rest
  '"' : '"' : rest -> "[]" ++ normal rest
  c : rest -> c : normal rest
  [] -> []
  where
    chars t = case t of
      '\'' : c : '\'' : ']' : rest -> Just ([c], rest)
      '\'' : c : '\'' : ',' : rest -> (\(cs, r) -> (c : cs, r)) <$> chars rest
      _ -> Nothing

-- | Why hago accepts a mutant that GHC rejects as ill typed, if it does
-- (Right), or how the mutant was judged otherwise (Left).
judgeMutant :: FilePath -> FilePath -> [D] -> IO (Either String (Maybe String))
judgeMutant hago dir p = do
  let src = dir </> "mutant.hgo"
  writeFile src (showProgram p)
  writeFile (dir </> "Mutant.hs") (haskell (showProgram p))
  (c1, t1) <- run 60 dir "ghc" ["-fno-code", "-v0", "-outputdir", dir </> "ghcm", dir </> "Mutant.hs"]
  case c1 of
    -- ill typed for GHC: a type that is not the one expected, not one GHC
    -- cannot choose (Hago defaults more)
    ExitFailure _ | any (`isInfixOf` t1) ["Couldn't match", "No instance for", "Could not deduce", "Occurs check"], not ("mbiguous" `isInfixOf` t1) -> do
      (c2, _) <- run 20 dir hago ["check", src]
      pure $ case c2 of
        ExitSuccess -> Right (Just t1)
        _ -> Left "mutants rejected by both"
    ExitSuccess -> pure (Left "mutants GHC accepts")
    _ -> pure (Left "mutants GHC rejects for another reason")
