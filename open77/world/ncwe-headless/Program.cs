// SPDX-License-Identifier: GPL-3.0-only
// Headless NCWE export: imports glTF/GLB models as custom meshes, places them with one shared
// transform and exports the result as an OPEN//77 world resource. No window, no renderer, so it
// runs on Linux (NCWE.Studio and NCWE.Render are Windows-only). Builds against an NCWE-CE checkout
// (https://github.com/Open2077/NCWE-CE, GPL-3.0); this file is GPL-3.0 as well (see LICENSE here).
// Changes for the OPEN//77 shop kit: generic names, --footprint for --list-footprint/--clear-footprint.
//
//   ncwe-headless --game <Cyberpunk 2077 dir> --resource <out resource dir> --name <project>
//                 --at x,y,z,yawDegrees [--work <dir>] [--textures 2048] [--surface-textures 4096]
//                 [--streaming 0] [--collision boxes.json] [--lights lights.json]
//                 [--footprint x0,y0,z0,x1,y1,z1]
//                 [--cook-test | --list-footprint | --clear-footprint] model.glb [model.glb ...]
// --textures, --surface-textures and --streaming take one value for every model or per-model values,
// comma-separated:
//   --textures 2048,Corner24_Shell=1024    largest texture side in px (a power of two, 256..4096)
//   --surface-textures 1024                the same for the normal, roughness and metalness maps only,
//                                          when smaller than --textures (the colour keeps its size)
//   --streaming Corner24_Products=50       metres from the --at point within which the game streams
//                                          the model in (0: from its size, 120 m or more)
// --footprint is the shop's box in the store frame (metres): --list-footprint lists the game's own
// objects inside it, --clear-footprint deletes the small ones (see the warning in world/README.md).
// A model is named by its file name without the extension.
// Exit code 3 when a piece could not be cooked and was left out (the export still runs without it).
using System.Collections.Immutable;
using System.Numerics;
using NCWE.Core;
using NCWE.Export;
using NCWE.Formats;
using NCWE.Formats.CustomMeshes;

static string Arg(string[] args, string name, string? fallback = null)
{
    int i = Array.IndexOf(args, name);
    if (i >= 0 && i + 1 < args.Length) return args[i + 1];
    return fallback ?? throw new ArgumentException("missing " + name);
}

// A value for each model from a list such as "2048,Corner24_Shell=1024": a bare value is every
// model's, "name=value" one model's (its own value wins). A name that is not a model is refused,
// so a typo cannot leave a model at the default unnoticed.
static Dictionary<string, T> PerModel<T>(string[] args, string option, IReadOnlyList<string> labels, string fallback, Func<string, T> parse)
{
    T every = parse(fallback);
    var values = new Dictionary<string, T>(StringComparer.OrdinalIgnoreCase);
    foreach (var item in Arg(args, option, fallback).Split(',', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries))
    {
        int eq = item.IndexOf('=');
        if (eq < 0) { every = parse(item); continue; }
        string label = item[..eq].Trim();
        if (!labels.Contains(label, StringComparer.OrdinalIgnoreCase))
            throw new ArgumentException($"{option}: no model named {label} (models: {string.Join(", ", labels)})");
        values[label] = parse(item[(eq + 1)..].Trim());
    }
    foreach (var label in labels) values.TryAdd(label, every);
    return values;
}

var argv = args;
int maxTriangles = 150_000;
int dropped = 0;
var invariant = System.Globalization.CultureInfo.InvariantCulture;
string game = Arg(argv, "--game");
string resource = Path.GetFullPath(Arg(argv, "--resource"));
string name = Arg(argv, "--name", "headless");
string work = Path.GetFullPath(Arg(argv, "--work", Path.Combine(Path.GetTempPath(), "ncwe-headless")));
var at = Arg(argv, "--at").Split(',').Select(s => float.Parse(s, invariant)).ToArray();
if (at.Length != 4) throw new ArgumentException("--at x,y,z,yaw");
// Options take a value; switches stand alone. Everything else is a model.
var options = new HashSet<string> { "--game", "--resource", "--name", "--work", "--textures", "--surface-textures", "--streaming", "--at", "--collision", "--lights", "--footprint" };
var switches = new HashSet<string> { "--cook-test", "--list-footprint", "--clear-footprint" };
var models = new List<string>();
for (int i = 0; i < argv.Length; i++)
{
    if (options.Contains(argv[i])) { i++; continue; }
    if (switches.Contains(argv[i])) continue;
    if (argv[i].StartsWith("--")) throw new ArgumentException("unknown option " + argv[i]);
    models.Add(Path.GetFullPath(argv[i]));
}
if (models.Count == 0) throw new ArgumentException("no models");
var labels = models.Select(m => Path.GetFileNameWithoutExtension(m)).ToList();
// Texture sizes as NCWE Studio offers them; the cook fits each texture to the power of two at or below.
Func<string, int> Size(string option) => v =>
    int.TryParse(v, System.Globalization.NumberStyles.None, invariant, out int px) && px is >= 256 and <= 4096 && (px & (px - 1)) == 0
        ? px : throw new ArgumentException($"{option}: {v} is not a power of two from 256 to 4096");
var textureSizes = PerModel(argv, "--textures", labels, "2048", Size("--textures"));
// Normal maps (BC5, a byte per pixel) cost twice a colour map (BC1): the package shrinks most there.
var surfaceSizes = PerModel(argv, "--surface-textures", labels, "4096", Size("--surface-textures"));
// Streaming distances (NCWE's AuthoredPlacement.StreamingDistance), 0 for the size-based default.
var streaming = PerModel(argv, "--streaming", labels, "0", v =>
    float.TryParse(v, System.Globalization.NumberStyles.Float, invariant, out float m) && float.IsFinite(m) && m >= 0 && m <= AuthoredPlacement.MaxStreamingDistance
        ? m : throw new ArgumentException($"--streaming: {v} is not a distance from 0 to {AuthoredPlacement.MaxStreamingDistance:0} m"));

var progress = new Progress<string>(m => Console.WriteLine("  " + m));
Directory.CreateDirectory(work);
Console.WriteLine($"game: {game}");
using var index = new GameArchiveIndex(game);
await index.BuildAsync(progress);
Console.WriteLine($"indexed {index.ArchiveCount} archives, {index.Meshes.Length} meshes, {index.Sectors.Length} sectors");

var library = new CustomMeshLibrary(Path.Combine(work, "CustomMeshes"));
index.Custom = library;

// One placement for every module: they share the store-local frame (metres, +Z up, +Y into the
// store), turned by the yaw about +Z (counter-clockwise, 0 = store +Y on world +Y) and moved to the origin.
var transform = new PlacementTransform(new Vector3(at[0], at[1], at[2]),
    Quaternion.CreateFromAxisAngle(Vector3.UnitZ, at[3] * MathF.PI / 180f), Vector3.One).Validated();

var added = ImmutableDictionary.CreateBuilder<string, AuthoredPlacement>();
foreach (var model in models)
{
    string label = Path.GetFileNameWithoutExtension(model);
    Console.WriteLine($"import {label}");
    var source = library.Prepare(model);
    var analysis = library.Analyze(source);
    // Keep the file's own origin (Pivot.Original): every module is authored around the same point.
    var settings = analysis.Detected with { Pivot = CustomPivot.Original, MaxTextureSize = textureSizes[label], ImportMaterials = true };
    var info = library.Import(source, label, settings, progress);
    Console.WriteLine($"  -> {info.Id}: {info.Vertices} vertices, {info.Triangles} triangles, {info.Submeshes} submeshes, {info.Materials.Length} materials");
    foreach (var w in info.Warnings) Console.WriteLine("  warning: " + w);
    // Surface maps (normal, roughness, metalness) under their own, smaller size: the library's copies
    // are written over before the cook, which then fits them no further. A file that is also a colour
    // or emissive map keeps the colour's size.
    if (surfaceSizes[label] < textureSizes[label])
    {
        string folder = library.TexturesFolder(info.Id);
        var colour = info.Materials.SelectMany(m => new[] { m.BaseColorTexture, m.EmissiveTexture }).OfType<string>().ToHashSet();
        int shrunk = 0;
        foreach (var file in info.Materials.SelectMany(m => new[] { m.NormalTexture, m.RoughnessTexture, m.MetalnessTexture })
                     .OfType<string>().Distinct().Where(f => !colour.Contains(f)))
        {
            string path = Path.Combine(folder, file);
            if (TextureFiles.Size(path) is not { } px || Math.Max(px.Width, px.Height) <= surfaceSizes[label]) continue;
            var image = TextureFiles.Fit(TextureFiles.Load(path), surfaceSizes[label]);
            if (new FileInfo(path).LinkTarget is not null) File.Delete(path);   // never write through a link
            TextureFiles.SavePng(image, path);
            shrunk++;
        }
        Console.WriteLine($"  surface maps up to {surfaceSizes[label]} px: {shrunk} made smaller");
    }
    // The game measures a node's streaming distance from its position, the --at point: a distance
    // shorter than the model's own reach from that point would unload it around a player standing in it.
    float? reach = streaming[label] > 0 ? streaming[label] : null;
    float farthest = Enumerable.Range(0, 8).Max(i => new Vector3((i & 1) == 0 ? info.Bounds.Min.X : info.Bounds.Max.X,
        (i & 2) == 0 ? info.Bounds.Min.Y : info.Bounds.Max.Y, (i & 4) == 0 ? info.Bounds.Min.Z : info.Bounds.Max.Z).Length());
    if (reach is float r && r <= farthest)
        throw new ArgumentException($"--streaming: {label} at {r:0.#} m is within its own geometry, which reaches {farthest:0.#} m from the --at point");
    Console.WriteLine($"  textures up to {textureSizes[label]} px, streamed in within " + (reach is float d ? $"{d:0.#} m of the --at point (geometry reaches {farthest:0.#} m)" : "its size-based distance (120 m or more)"));
    // WolvenKit's mesh importer loses the indices of some dense pieces: a big model is split into
    // one library mesh per material (each with only its own material); a part that still fails is
    // split into its pieces, and a piece that fails alone is left out (reported).
    var parts = info.Triangles > maxTriangles ? Split(library, info, (i, s) => s.Material, "m") : [info];
    foreach (var part in parts)
    {
        var accepted = new List<CustomMeshInfo>();
        if (TryCook(library, index, part, out var error)) accepted.Add(part);
        else
        {
            Console.WriteLine($"  cook failed for {part.Name}: {error}; splitting it into its pieces");
            foreach (var piece in Split(library, part, (i, s) => i, "p"))
                if (TryCook(library, index, piece, out var pieceError)) accepted.Add(piece);
                else { Console.WriteLine($"  LEFT OUT {piece.Name} ({piece.Triangles} triangles): {pieceError}"); dropped++; }
        }
        foreach (var a in accepted)
        {
            string id = "a:" + a.Id;
            added[id] = new AuthoredPlacement(id, a.Name, new MeshReference(a.Hash, a.MeshPath), transform) { StreamingDistance = reach };
        }
    }
}
Console.WriteLine(dropped == 0 ? "all meshes cooked" : $"{dropped} piece(s) left out");
// A left-out piece is a hole in the store (empty shelves): exit 3, so --cook-test and build-world can stop on it.
if (dropped > 0) Environment.ExitCode = 3;
if (argv.Contains("--cook-test")) return;

// Collision: boxes in the store frame (metres, Z up, +Y into the store) from a JSON list
// [{"min":[x,y,z],"max":[x,y,z]}] (world/tools/glb_boxes_json.py reads them from a collision GLB in vertex
// order), exported as box shapes of authored collision actors placed like the meshes.
var collisions = ImmutableDictionary.CreateBuilder<string, AuthoredCollision>();
int ci = Array.IndexOf(argv, "--collision");
if (ci >= 0)
{
    string path = Path.GetFullPath(argv[ci + 1]);
    var boxes = new List<CollisionShape>();
    foreach (var item in System.Text.Json.Nodes.JsonNode.Parse(File.ReadAllText(path))!.AsArray())
    {
        Vector3 V(string key) { var a = item![key]!.AsArray(); return new((float)a[0]!, (float)a[1]!, (float)a[2]!); }
        var min = V("min"); var max = V("max");
        var half = Vector3.Max((max - min) / 2, new Vector3(.01f));
        boxes.Add(new CollisionShape(CollisionShapeKind.Box, (min + max) / 2, Quaternion.Identity, half).Validated());
        Console.WriteLine($"  box x[{min.X:F2},{max.X:F2}] y[{min.Y:F2},{max.Y:F2}] z[{min.Z:F2},{max.Z:F2}]");
    }
    int n = 0;
    foreach (var chunk in boxes.Chunk(64))
    {
        string cid = $"c:{name}-{n:D2}";
        collisions[cid] = new AuthoredCollision(cid, $"{name} collision {n + 1}", transform, [.. chunk]);
        n++;
    }
    Console.WriteLine($"collision: {boxes.Count} boxes in {n} actor(s) from {Path.GetFileName(path)}");
}

// Lights from the store's lights.json (store-local metres, Blender XYZ Euler degrees, Cycles watts):
// spots stay spots (pointing down their local -Z like Blender's, which the game's lights share),
// points stay points and area lights (long LED lines, panels) become points, since an element
// carries no area size. Brightness follows the look, not the watts: lumen = 8 x W within 60..1200,
// reach from the power within 1.5..8 m.
var elements = ImmutableDictionary.CreateBuilder<string, AuthoredElement>();
int li = Array.IndexOf(argv, "--lights");
if (li >= 0)
{
    var storeMatrix = Matrix4x4.CreateFromQuaternion(transform.Rotation);
    foreach (var light in System.Text.Json.Nodes.JsonNode.Parse(File.ReadAllText(Path.GetFullPath(argv[li + 1])))!["lights"]!.AsArray())
    {
        float[] F(string key) => light![key]!.AsArray().Select(v => (float)v!).ToArray();
        var pos = F("position"); var rot = F("rotation_deg"); var color = F("color");
        float watts = (float)light!["power_w"]!; float kelvin = light["kelvin"] is { } k ? (float)k : -1;
        string type = (string)light["type"]!;
        var local = Matrix4x4.CreateRotationX(rot[0] * MathF.PI / 180) * Matrix4x4.CreateRotationY(rot[1] * MathF.PI / 180) * Matrix4x4.CreateRotationZ(rot[2] * MathF.PI / 180);
        var worldRotation = Quaternion.Normalize(Quaternion.CreateFromRotationMatrix(local * storeMatrix));
        var worldPosition = Vector3.Transform(new Vector3(pos[0], pos[1], pos[2]), transform.Rotation) + transform.Position;
        var kind = type == "spot" ? LightKind.Spot : LightKind.Point;
        var props = new ElementProperties(ElementKind.Light)
        {
            LightType = kind, Color = new Vector3(color[0], color[1], color[2]), Temperature = kelvin > 0 ? kelvin : -1,
            Intensity = Math.Clamp(watts * 8, 60, 1200), Radius = Math.Clamp(MathF.Sqrt(watts) * 0.8f, 1.5f, 8f),
            InnerAngle = light["cone_deg"] is { } cone ? (float)cone * 0.35f : 25, OuterAngle = light["cone_deg"] is { } cone2 ? (float)cone2 * 0.5f : 38
        };
        string eid = "e:" + Guid.NewGuid().ToString("N");
        elements[eid] = new AuthoredElement(eid, (string)light["name"]!, props, new PlacementTransform(worldPosition, worldRotation, Vector3.One)).Validated();
    }
    Console.WriteLine($"lights: {elements.Count} ({elements.Values.Count(e => e.Properties.LightType == LightKind.Spot)} spots)");
}

// The game's own objects standing inside the store: --list-footprint lists them, --clear-footprint
// deletes the small ones (props, litter, decals, small collision). Large pieces (street, sidewalk,
// building parts over 8 m) are kept and listed, deleting them would open holes outside the store.
// Footprint in the store frame: --footprint x0,y0,z0,x1,y1,z1 (the shop's box, metres).
var modified = ImmutableDictionary.CreateBuilder<string, PlacementEdit>();
var sources = ImmutableDictionary.CreateBuilder<ulong, ResourceIdentity>();
bool listFootprint = argv.Contains("--list-footprint"), clearFootprint = argv.Contains("--clear-footprint");
if (listFootprint || clearFootprint)
{
    var inverse = Quaternion.Inverse(transform.Rotation);
    Vector3 Local(Vector3 world) => Vector3.Transform(world - transform.Position, inverse);
    var fp = Arg(argv, "--footprint").Split(',').Select(v => float.Parse(v, invariant)).ToArray();
    if (fp.Length != 6 || fp[3] <= fp[0] || fp[4] <= fp[1] || fp[5] <= fp[2]) throw new ArgumentException("--footprint x0,y0,z0,x1,y1,z1 (min then max, store frame)");
    bool Inside(Vector3 l, float margin = 0) => l.X > fp[0] - margin && l.X < fp[3] + margin && l.Y > fp[1] - margin && l.Y < fp[4] + margin && l.Z > fp[2] && l.Z < fp[5];
    var corners = new[] { new Vector3(fp[0] - 0.05f, fp[1] - 0.15f, fp[2] - 0.2f), new Vector3(fp[3] + 0.05f, fp[1] - 0.15f, fp[2] - 0.2f), new Vector3(fp[0] - 0.05f, fp[4] + 0.25f, fp[2] - 0.2f), new Vector3(fp[3] + 0.05f, fp[4] + 0.25f, fp[2] - 0.2f), new Vector3(fp[0] - 0.05f, fp[1] - 0.15f, fp[5] + 0.3f), new Vector3(fp[3] + 0.05f, fp[4] + 0.25f, fp[5] + 0.3f) }
        .Select(c => Vector3.Transform(c, transform.Rotation) + transform.Position).ToArray();
    var areaMin = corners.Aggregate(Vector3.Min) - new Vector3(1); var areaMax = corners.Aggregate(Vector3.Max) + new Vector3(1);
    var world = index.Worlds.Single(w => w.Path.EndsWith("\\03_night_city.streamingworld", StringComparison.OrdinalIgnoreCase));
    var catalog = await index.LoadWorldCatalogAsync(world.Hash, progress);
    var hits = catalog.Descriptors.Where(d => d.HasValidBounds && !d.IsQuestDependent
        && d.GameBounds.Min.X <= areaMax.X && d.GameBounds.Max.X >= areaMin.X && d.GameBounds.Min.Y <= areaMax.Y && d.GameBounds.Max.Y >= areaMin.Y
        && d.GameBounds.Min.Z <= areaMax.Z && d.GameBounds.Max.Z >= areaMin.Z).GroupBy(d => d.Sector.Hash).Select(g => g.First()).ToList();
    Console.WriteLine($"footprint: {hits.Count} sectors overlap the store");
    int kept = 0, skipped = 0;
    foreach (var d in hits)
    {
        SectorSnapshot snap;
        try { snap = await index.LoadSectorAsync(d.Sector.Hash); }
        catch (Exception ex) { Console.WriteLine($"  skip sector {d.Sector.Path}: {ex.Message}"); if (skipped++ == 0) Console.WriteLine(ex.ToString()); continue; }
        var candidates = snap.Placements.Concat(snap.CollisionActors.Select(snap.CollisionPlacement));
        foreach (var p in candidates)
        {
            var local = Local(p.Transform.Position);
            if (!Inside(local) || !p.CanEdit) continue;
            float size;
            if (p.Collision is { } actor)
                size = actor.Shapes.Select(s => s.IsMesh ? 99f : 2 * MathF.Max(s.Size.X, MathF.Max(s.Size.Y, s.Size.Z))).DefaultIfEmpty(0).Max();
            else if (p.Mesh is { } mesh)
            {
                try { var asset = await index.LoadMeshAsync(mesh.Hash); var e = asset.Bounds.Size * p.Transform.Scale; size = MathF.Max(e.X, MathF.Max(e.Y, e.Z)); }
                catch { size = 99; }
            }
            else size = 0;
            bool small = size <= 8f;
            string what = $"{p.Source.NodeType} {(p.Mesh?.Path ?? p.Name)} local({local.X:F1},{local.Y:F1},{local.Z:F1}) size {size:F1} m";
            if (small && clearFootprint)
            {
                modified[p.Id] = new PlacementEdit(p.Source, Deleted: true);
                sources[snap.Resource.Hash] = snap.Resource;
                Console.WriteLine("  delete " + what);
            }
            else { Console.WriteLine((small ? "  inside " : "  KEEP (large) ") + what); kept++; }
        }
    }
    Console.WriteLine($"footprint: {modified.Count} deleted, {kept} kept");
    if (listFootprint) return;
}

var project = ProjectData.Create(name) with { Sources = sources.ToImmutable(), Changes = ChangeSet.Empty with { Added = added.ToImmutable(), Collisions = collisions.ToImmutable(), Modified = modified.ToImmutable(), Elements = elements.ToImmutable() } };
string exportDir = Path.Combine(work, "export");
if (Directory.Exists(exportDir)) Directory.Delete(exportDir, true);
var chosen = added.Values.Where(a => a.StreamingDistance is not null).GroupBy(a => a.StreamingDistance!.Value).OrderBy(g => g.Key)
    .Select(g => $"{g.Count()} within {g.Key:0.#} m").ToList();
Console.WriteLine($"export: {added.Count} meshes{(chosen.Count > 0 ? " (streamed: " + string.Join(", ", chosen) + ")" : "")}, {collisions.Count} collision actor(s)");
var result = await ModExporter.ExportAsync(project, index, exportDir, progress);
Console.WriteLine($"  files: {result.Manifest.Files.Length}, added: {result.Manifest.Added}");

Directory.CreateDirectory(resource);
var report = Open77ResourceExporter.Write(result, resource);
Console.WriteLine($"resource {report.ResourceName} v{report.Version}: {report.PackagePath} ({report.PackageBytes / 1048576.0:F1} MB), required mod {report.RequiredModId}");
foreach (var note in report.Notes) Console.WriteLine("  note: " + note);

static bool TryCook(CustomMeshLibrary library, GameArchiveIndex index, CustomMeshInfo info, out string error)
{
    try { library.Cook(info.Hash, index, null, default); error = ""; return true; }
    catch (InvalidDataException ex) { error = ex.Message; return false; }
}

static List<CustomMeshInfo> Split(CustomMeshLibrary library, CustomMeshInfo info, Func<int, CustomSubmesh, int> key, string tag)
{
    var geometry = library.Geometry(info);
    var original = System.Text.Json.Nodes.JsonNode.Parse(File.ReadAllText(Path.Combine(library.Folder(info.Id), "custom.json")))!.AsObject();
    var ids = new List<string>();
    foreach (var group in geometry.Submeshes.Select((s, i) => (s, i)).GroupBy(x => key(x.i, x.s)).OrderBy(g => g.Key))
    {
        string name = $"{info.Name} {tag}{group.Key}";
        string id = CustomMeshPaths.NewId(name);
        string folder = library.Folder(id);
        Directory.CreateDirectory(Path.Combine(folder, "textures"));
        // Only the materials this part wears, renumbered; their textures are linked, not copied.
        var used = group.Select(x => x.s.Material).Distinct().Order().ToArray();
        foreach (var m in used)
        {
            var material = info.Materials[m];
            foreach (var t in new[] { material.BaseColorTexture, material.RoughnessTexture, material.MetalnessTexture, material.NormalTexture, material.EmissiveTexture })
            {
                if (t is null || File.Exists(Path.Combine(folder, "textures", t))) continue;
                string target = Path.Combine(library.TexturesFolder(info.Id), t);
                File.CreateSymbolicLink(Path.Combine(folder, "textures", t), File.ResolveLinkTarget(target, true)?.FullName ?? target);
            }
        }
        var submeshes = group.Select(x => x.s with { Material = Array.IndexOf(used, x.s.Material) }).ToImmutableArray();
        using (var stream = File.Create(Path.Combine(folder, "geometry.bin"))) new CustomGeometry(submeshes).Write(stream);
        var json = original.DeepClone().AsObject();
        json["Id"] = id; json["Name"] = name;
        json["Materials"] = new System.Text.Json.Nodes.JsonArray(used.Select(m => original["Materials"]!.AsArray()[m]!.DeepClone()).ToArray());
        json["Vertices"] = submeshes.Sum(s => s.Positions.Length);
        json["Triangles"] = submeshes.Sum(s => s.TriangleCount);
        json["Submeshes"] = submeshes.Length;
        json.Remove("MeshPath"); json.Remove("Hash");
        File.WriteAllText(Path.Combine(folder, "custom.json"), json.ToJsonString());
        ids.Add(id);
    }
    library.Reload();
    var result = ids.Select(i => library.Get(i) ?? throw new InvalidOperationException("split part not loaded: " + i)).ToList();
    Console.WriteLine($"  split {info.Name} into {result.Count}: " + string.Join(", ", result.Select(r => $"{r.Name.Split(' ')[^1]} ({r.Triangles})")));
    return result;
}
