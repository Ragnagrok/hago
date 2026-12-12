-- bench/lens-particles-hand.hgo: the record updates the lenses stand for, x then y;
-- the fields strict, as Hago's are.
data Point = Point {x :: !Double, y :: !Double}

data Particle = Particle {pos :: !Point, vel :: !Point}

step :: [Particle] -> [Particle]
step = map (\p -> let q = p {pos = (pos p) {x = x (pos p) + x (vel p)}} in q {pos = (pos q) {y = y (pos q) + y (vel q)}})

particles :: [Particle]
particles = [Particle (Point (fromIntegral i) 0) (Point 1 (fromIntegral (i `mod` 7))) | i <- [1 .. 5000 :: Int]]

run :: Int -> [Particle] -> [Particle]
run n ps = if n == 0 then ps else let ps' = step ps in sum (map (x . pos) ps') `seq` run (n - 1) ps'

main :: IO ()
main = do
  let ps = run 2000 particles
  print (sum (map (x . pos) ps), sum (map (y . pos) ps))
