package glue

import "math"

// Distance is the Go code of the package hago.test/shapes, which its module
// Shapes.Point uses.
func Distance(x1, y1, x2, y2 float64) float64 { return math.Hypot(x2-x1, y2-y1) }
