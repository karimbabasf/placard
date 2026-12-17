// run: tests/run-namer.sh
import Foundation

var fails = 0
func eq<T: Equatable>(_ got: T, _ want: T, _ what: String) {
    if got != want { fails += 1 }
    print(got == want ? "ok  " : "FAIL", what, got == want ? "" : "-> \(got), want \(want)")
}
let reply = """
Here you go:
{"windows":[{"id":101,"group":"acme","task":"login form fix in the worker"},
{"id":"102","group":"Thanks AI","task":"Badge copy."},{"id":103,"group":"","task":"x"},{"id":999,"group":"Stray","task":"a"}]}
"""
let p = Namer.parse(reply, ids: [101, 102, 103])
eq(p[101], Namer.Pick(group: "Acme", task: "login form fix"), "lowercase group capitalized, task cut to 3 words")
eq(p[102], Namer.Pick(group: "ThanksAI", task: "Badge copy"), "two words joined, string id, trailing dot dropped")
eq(p[103] == nil, true, "empty group dropped")
eq(p[999] == nil, true, "unknown id dropped")
eq(Namer.parse("no json here", ids: [1]).isEmpty, true, "prose only gives nothing")
eq(Namer.oneWord("Phosphor"), "Phosphor", "one word kept")
eq(Namer.oneWord("gravity labs dashboard"), "Gravity", "long multi word cut to first")
eq(Namer.oneWord("MacBook"), "MacBook", "own capitals kept")
eq(Namer.slug("/Users/k/Developer/Apps/Business site"), "-Users-k-Developer-Apps-Business-site", "transcript folder slug")
eq(Namer.slug("/Users/k/a_b.c"), "-Users-k-a-b-c", "slug dashes underscores and dots")
let req = Namer.request([.init(id: 7, title: "Terminal tab colors", prompt: "make the tool self deciding", cwd: NSHomeDirectory())],
                        groups: [(name: "Acme", tasks: ["login form fix"])], projects: ["placard", "acme"], notes: "# comment\nPlacard: terminal window labels\n")
eq(req.contains("- Placard: terminal window labels"), true, "notes listed, comment skipped")
eq(req.contains("- Acme: login form fix"), true, "open groups listed with tasks")
eq(req.contains("id 7: agent's name for it \"Terminal tab colors\", folder ~, first message"), true, "window line")
print(fails == 0 ? "all passed" : "\(fails) failed")
exit(fails == 0 ? 0 : 1)
