// Checks the Windows/Ubuntu book code (desktop/CleanPage.Shared/Books.cs) against the Swift rules (Dec 30, 2026).
//
//   python3 swift_rules.py write <dir>                  a book file made by the Swift rules
//   dotnet run --project tools/bookcheck -- <dir>       opens it here, checks every fingerprint and the version,
//                                                       and writes csharp-*.cleanbook
//   python3 swift_rules.py read <dir>/csharp-*.cleanbook   reads those back by the Swift rules
//
//   dotnet run --project tools/bookcheck -- model <dir>  the book rules in the shared model on two pretend
//                                                       computers (ModelCheck.cs)
//
// Exit code 0 when everything matches. Made-up content only.
using System.Globalization;
using System.Text.Json.Nodes;
using CleanPage;

if (args.Length > 1 && args[0] == "model") return ModelCheck.Run(args[1]);     // the book rules on pretend computers

string dir = args.Length > 0 ? args[0] : ".";
int problems = 0;
void Check(bool ok, string what) { if (!ok) { problems++; Console.WriteLine("PROBLEM: " + what); } }

// 1. A book file made by the Swift rules opens, and the fingerprints and version come out the same here.
string swiftFile = Path.Combine(dir, "swift.cleanbook");
var expected = JsonNode.Parse(File.ReadAllText(Path.Combine(dir, "expected.json")))!.AsObject();
var (m, start) = BookFile.Read(swiftFile);
Check(m.Version == expected["version"]!.GetValue<string>(), "version in the manifest");
var prints = new Dictionary<Guid, string>();
var extracted = new Dictionary<Guid, string>();
var exp = expected["pages"]!.AsArray();
var expSettings = expected["settingsJson"]!.AsArray();
byte[] raw = File.ReadAllBytes(swiftFile);
for (int i = 0; i < m.Pages.Count; i++)
{
    var p = m.Pages[i];
    string mine = BookFile.Fingerprint(p.Record, p.Length);
    Check(mine == exp[i]!["fingerprint"]!.GetValue<string>(), $"fingerprint of page {i + 1}: here {mine}, Swift {exp[i]!["fingerprint"]}");
    Check(SwiftText.SettingsJson(p.Record.Settings) == expSettings[i]!.GetValue<string>(),
          $"settings text of page {i + 1}: here {SwiftText.SettingsJson(p.Record.Settings)}, Swift {expSettings[i]}");
    prints[p.Id] = mine;
    string target = Path.Combine(dir, "page-" + i + Path.GetExtension(p.FileName));
    Check(BookFile.Extract(p, swiftFile, start, target), $"extracting page {i + 1}");
    Check(File.ReadAllBytes(target).AsSpan().SequenceEqual(raw.AsSpan((int)(start + p.Offset), (int)p.Length)), $"page {i + 1}'s file is the same");
    extracted[p.Id] = target;
}
Check(BookFile.Version(m.Book, prints) == m.Version, $"version worked out here: {BookFile.Version(m.Book, prints)}, Swift {m.Version}");
var second = m.Pages[1].Record;
Check(second.Hidden && second.Rotation == 3 && second.Details.Notes == "private" && second.Details.About == "Line one\nline two", "details of page 2");
Check(m.Book.Layout == BookLayout.BookPage && m.Book.Cloth == BookCloth.Plum && m.Book.CoverId == m.Pages[1].Id, "book settings");

// A project file written back here keeps the corners exactly as they came (so the fingerprint stays the same).
var again = ProjectRecord.FromJson(second.ToJson())!;
Check(BookFile.Fingerprint(again, m.Pages[1].Length) == prints[m.Pages[1].Id], "fingerprint after writing the project file here");

// 2. Book files written here: the same book sent on, and a new book of pages edited here (corners as floats).
var sent = new BookFile.Manifest { From = new BookSender("Sam Rivera", Guid.NewGuid()), Device = "Ubuntu", Book = m.Book.Copy(), Version = m.Version };
foreach (var p in m.Pages) sent.Pages.Add(new BookFile.Page { Id = p.Id, Kind = p.Kind, Record = p.Record, FileName = p.FileName, Fingerprint = prints[p.Id] });
BookFile.Write(sent, extracted, Path.Combine(dir, "csharp-sent.cleanbook"));

var edited = ProjectRecord.FromJson(m.Pages[0].Record.ToJson())!;
edited.Id = Guid.NewGuid();
edited.Quad = new[] { 12.3456f, 20.00005f, 4031.96875f, 18.5f, 4020.1234f, 2990.0001f, 10.25f, 3001.77777f };   // as dragged here
edited.QuadFile = null;
edited.Settings = edited.Settings with { Margin = 0.1 + 0.2, Whitening = 1.0 / 3, MarginR = true };
edited.Details = new PageDetails("2026", "Ink", "", "", "");
var book = new BookRecord { Title = "Made on Ubuntu", Pages = { edited.Id }, PageWidth = 8.5, PageHeight = 11, Margin = 1 };
string photo = extracted[m.Pages[0].Id];
var made = new BookFile.Manifest { From = new BookSender("Sam Rivera", Guid.NewGuid()), Device = "Ubuntu", Book = book };
string fp = BookFile.Fingerprint(edited, BookFile.FileSize(photo));
made.Pages.Add(new BookFile.Page { Id = edited.Id, Kind = BookFile.PageKind.Original, Record = edited, FileName = "original.jpg", Fingerprint = fp });
made.Version = BookFile.Version(book, new Dictionary<Guid, string> { [edited.Id] = fp });
BookFile.Write(made, new Dictionary<Guid, string> { [edited.Id] = photo }, Path.Combine(dir, "csharp-new.cleanbook"));

// Read back here too.
var (back, _) = BookFile.Read(Path.Combine(dir, "csharp-new.cleanbook"));
Check(back.Version == made.Version && BookFile.Fingerprint(back.Pages[0].Record, back.Pages[0].Length) == fp, "own book file read back");

// 3. Books.json round trip, and the small text rules.
string store = Path.Combine(dir, "Books.json");
var bs = new BookStore(store);
bs.Save(new[] { m.Book, book });
bs.Flush();
var loaded = bs.Load();
Check(loaded.Count == 2 && loaded[0].ToJson().ToJsonString() == m.Book.ToJson().ToJsonString(), "Books.json round trip");
Check(SwiftText.Description(8) == "8.0" && SwiftText.Description(8.27) == "8.27" && SwiftText.Description(0.1 + 0.2) == "0.30000000000000004"
      && SwiftText.JsonNumber(10) == "10" && SwiftText.Description(1e-5) == "1e-05", "number texts");
Check(SwiftText.Fixed4(0.03125) == "0.0312" && SwiftText.Fixed4(0.09375) == "0.0938" && SwiftText.Fixed4(1234.5) == "1234.5000"
      && SwiftText.Fixed4(-0.00001) == "-0.0000", "%.4f texts");
try { File.WriteAllText(Path.Combine(dir, "bad.cleanbook"), "not a book"); BookFile.Read(Path.Combine(dir, "bad.cleanbook")); Check(false, "a bad file is refused"); }
catch (BookFile.Problem e) { Check(e.Kind == BookFile.ProblemKind.NotABook, "a bad file is refused as not a book"); }

Console.WriteLine(problems == 0 ? "All book checks passed." : $"{problems} problems.");
return problems == 0 ? 0 : 1;
