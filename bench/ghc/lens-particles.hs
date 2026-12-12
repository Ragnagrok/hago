-- bench/lens-particles.hgo with microlens, its lenses written as makeLenses
-- would make them; the fields strict, as Hago's are.
import Lens.Micro
import Lens.Micro.Extras (view)

data Point = Point {_x :: !Double, _y :: !Double}

data Particle = Particle {_pos :: !Point, _vel :: !Point}

x, y :: Lens' Point Double
x f p = fmap (\v -> p {_x = v}) (f (_x p))
y f p = fmap (\v -> p {_y = v}) (f (_y p))

pos, vel :: Lens' Particle Point
pos f p = fmap (\v -> p {_pos = v}) (f (_pos p))
vel f p = fmap (\v -> p {_vel = v}) (f (_vel p))

step :: [Particle] -> [Particle]
step = over traversed (\p -> over (pos . x) (+ view (vel . x) p) (over (pos . y) (+ view (vel . y) p) p))

particles :: [Particle]
particles = [Particle (Point (fromIntegral i) 0) (Point 1 (fromIntegral (i `mod` 7))) | i <- [1 .. 5000 :: Int]]

run :: Int -> [Particle] -> [Particle]
run n ps = if n == 0 then ps else let ps' = step ps in sum (map (_x . _pos) ps') `seq` run (n - 1) ps'

main :: IO ()
main = do
  let ps = run 2000 particles
  print (sum (toListOf (traversed . pos . x) ps), sum (toListOf (traversed . pos . y) ps))
