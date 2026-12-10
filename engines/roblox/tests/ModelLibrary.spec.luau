-- the importer may scale uniformly, never stretch
check("same size fits", ModelLibrary.fits(Vector3.new(1, 2, 3), Vector3.new(1, 2, 3)))
check("uniform scale fits", ModelLibrary.fits(Vector3.new(0.1, 0.2, 0.3), Vector3.new(1, 2, 3)))
check("stretched does not fit", not ModelLibrary.fits(Vector3.new(1, 2, 6), Vector3.new(1, 2, 3)))
check("empty does not fit", not ModelLibrary.fits(Vector3.new(0, 0, 0), Vector3.new(1, 2, 3)))
-- a part turned a quarter about Y: its right is -Z, its up stays +Y
local axes = ModelLibrary.squareTurn(Vector3.new(0.01, 0, -1), Vector3.new(0, 1, 0.02))
check("square turn", axes ~= nil and axes[1] == Vector3.new(0, 0, -1) and axes[2] == Vector3.new(0, 1, 0))
check("world size swaps X and Z", ModelLibrary.worldSize(Vector3.new(1, 2, 3), axes :: any) == Vector3.new(3, 2, 1))
check("part size undoes it", ModelLibrary.partSize(Vector3.new(3, 2, 1), axes :: any) == Vector3.new(1, 2, 3))
check("degenerate turn", ModelLibrary.squareTurn(Vector3.new(1, 0, 0), Vector3.new(1, 0, 0)) == nil)
finish("ModelLibrary")
