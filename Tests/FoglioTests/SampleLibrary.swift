import AppKit
@testable import FoglioCore

/// Fictional stories, bugs, links and files for trying the app. Adding it to a
/// library that already has some of these items fills in what is empty, and
/// never replaces a description, status, date or file.
@MainActor
enum SampleLibrary {
    private struct Item {
        let title: String, type: TaskType, project: String, status: String, priority: TaskPriority
        var assignee: String?, label: String, due: Int?, points: Int?
        var parent: String?
        let text: String
    }

    private static let launch = "Launch the spring collection", proofs = "Send proofs to the printer"
    private static let returns = "Update the returns policy", shipping = "Rework shipping rates"

    private static let items: [Item] = [
        Item(title: launch, type: .story, project: "Studio launch", status: "In progress", priority: .high, assignee: "Mira", label: "Release", due: 9, points: 8, text: """
        Six product pages, one announcement and a mailing, all published on the same morning.

        ## Done when

        - [x] Prices are agreed
        - [ ] Every page has final copy and photography
        - [ ] The announcement is scheduled

        > Keep the old collection online until the new pages are checked.
        """),
        Item(title: "Review homepage copy", type: .task, project: "Studio launch", status: "In progress", priority: .urgent, assignee: "Mira", label: "Copy", due: 0, points: 2, parent: launch, text: """
        Read the headline and the three feature blurbs aloud. Cut anything that repeats.

        - [x] Headline
        - [ ] Feature blurbs
        - [ ] Button labels
        """),
        Item(title: "Approve product photography", type: .task, project: "Studio launch", status: "In review", priority: .high, assignee: "Jonah", label: "Design", due: 2, points: 3, parent: launch, text: """
        Choose one cover and two details for each product. **Natural light only**, on the grey background.
        """),
        Item(title: "Confirm launch date", type: .task, project: "Studio launch", status: "Done", priority: .normal, assignee: "Mira", label: "Release", due: -2, points: 1, parent: launch, text: """
        Agreed with the printer and the studio. Freeze on Tuesday, publish on Wednesday.
        """),
        Item(title: "Cover image is cropped on small screens", type: .bug, project: "Studio launch", status: "To do", priority: .high, assignee: "Priya", label: "Website", due: 3, points: 2, parent: launch, text: """
        ## Steps

        1. Open any product page
        2. Make the window narrower than 600 points

        **Expected:** the whole cover is visible.
        **Actual:** the top third is cut off.
        """),
        Item(title: "Schedule the announcement email", type: .task, project: "Studio launch", status: "Backlog", priority: .normal, assignee: nil, label: "Release", due: 8, points: 1, parent: launch, text: """
        Send at 9:00 to subscribers. Use the cover from the first product page.
        """),
        Item(title: proofs, type: .story, project: "Letterpress", status: "To do", priority: .high, assignee: "Jonah", label: "Print", due: 1, points: 5, text: """
        The printer needs final files two working days before the press run.

        | File | Pages | Paper |
        | --- | --- | --- |
        | Catalogue | 24 | Uncoated 120 g |
        | Postcards | 6 | Cotton 300 g |
        """),
        Item(title: "Export print-ready PDFs", type: .task, project: "Letterpress", status: "Done", priority: .high, assignee: "Jonah", label: "Print", due: -1, points: 2, parent: proofs, text: """
        Include 3 mm bleed and embed every font.
        """),
        Item(title: "Check the color profiles", type: .task, project: "Letterpress", status: "In progress", priority: .normal, assignee: "Priya", label: "Print", due: 0, points: 1, parent: proofs, text: """
        Compare the proof with the sample sheet. The green should be the ==darker== one.
        """),
        Item(title: "Crop marks are missing on page 4", type: .bug, project: "Letterpress", status: "To do", priority: .urgent, assignee: "Jonah", label: "Print", due: 0, points: 1, parent: proofs, text: """
        Only page 4 is affected. It was replaced after the first export.
        """),
        Item(title: returns, type: .story, project: "Operations", status: "To do", priority: .normal, assignee: "Priya", label: "Docs", due: 4, points: 3, text: """
        Extend returns from 14 to 30 days and say who pays for the postage.

        - [x] Agree the new period
        - [ ] Publish the page
        - [ ] Tell the support team
        """),
        Item(title: "Draft the new wording", type: .task, project: "Operations", status: "In progress", priority: .normal, assignee: "Priya", label: "Docs", due: 2, points: 1, parent: returns, text: """
        One short paragraph for each case: unopened, opened, and damaged.
        """),
        Item(title: "Footer still links to the old policy", type: .bug, project: "Operations", status: "To do", priority: .low, assignee: nil, label: "Website", due: 5, points: 1, parent: returns, text: """
        The link opens the 2024 page. The checkout link is correct.
        """),
        Item(title: shipping, type: .story, project: "Operations", status: "In progress", priority: .high, assignee: "Priya", label: "Finance", due: 12, points: 5, text: """
        Replace the flat rate with one based on weight, and offer free delivery on larger orders.

        ## Open questions

        - Does the threshold include tax?
        - Which carriers accept rolled prints?
        """),
        Item(title: "Compare shipping rates", type: .task, project: "Operations", status: "In progress", priority: .normal, assignee: "Jonah", label: "Finance", due: 5, points: 2, parent: shipping, text: """
        Three carriers, for parcels of 0.5, 1 and 5 kg. Put the results in the attached price list.
        """),
        Item(title: "Rate table shows last year’s prices", type: .bug, project: "Operations", status: "To do", priority: .high, assignee: "Priya", label: "Finance", due: 3, points: 1, parent: shipping, text: """
        The table on the delivery page was not updated in January.
        """),
        Item(title: "Fix shipping rate totals", type: .bug, project: "Operations", status: "In review", priority: .urgent, assignee: "Priya", label: "Finance", due: 1, points: 2, text: """
        Orders with two parcels are charged for one.

        ```swift
        let total = parcels.map(rate).reduce(0, +)
        ```
        """),
        Item(title: "Checkout undercharges for large orders", type: .bug, project: "Operations", status: "Backlog", priority: .normal, assignee: nil, label: "Finance", due: nil, points: nil, text: """
        Reported by support. It looks like the same cause as the shipping totals.
        """),
        Item(title: "Search misses names with accents", type: .bug, project: "Studio launch", status: "To do", priority: .normal, assignee: "Jonah", label: "Website", due: 6, points: 2, text: """
        Searching for “cafe” should also find “café”.
        """),
        Item(title: "Order paper samples", type: .task, project: "Letterpress", status: "To do", priority: .normal, assignee: "Jonah", label: "Print", due: 11, points: 1, text: """
        Ask for cotton 300 g and uncoated 120 g, two sheets of each.
        """),
        Item(title: "Archive last season’s files", type: .task, project: "Operations", status: "Backlog", priority: .low, assignee: nil, label: "Docs", due: nil, points: 1, text: """
        Move the autumn folder to the archive drive once the new collection is live.
        """)
    ]

    private static let links: [(String, TaskLinkKind, String)] = [
        (launch, .blockedBy, proofs),
        (launch, .relatesTo, "Search misses names with accents"),
        (shipping, .blockedBy, "Fix shipping rate totals"),
        ("Checkout undercharges for large orders", .duplicates, "Fix shipping rate totals"),
        ("Cover image is cropped on small screens", .relatesTo, "Approve product photography"),
        ("Order paper samples", .relatesTo, proofs),
        ("Archive last season’s files", .blockedBy, launch),
        (returns, .relatesTo, shipping)
    ]

    static func add(to store: Store) throws {
        func find(_ title: String) -> TaskItem? { store.tasks.first { $0.label == title } }
        let today = Calendar.current.startOfDay(for: Clock.now())
        func status(_ name: String) -> TaskBoardStatus? { store.statuses.first { $0.name.caseInsensitiveCompare(name) == .orderedSame } }
        for name in ["In review"] where status(name) == nil {
            _ = try store.addStatus(name: name, category: .inProgress)
        }
        // New tasks go to the top of a column, so the last one is added first.
        for item in items.reversed() where find(item.title) == nil {
            let task = TaskItem(label: item.title, lane: store.defaultLane, meta: item.text, priority: item.priority, project: item.project,
                                assignee: item.assignee, labels: [item.label],
                                dueDate: item.due.flatMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }, estimate: item.points)
            store.addTask(task)
            if let match = status(item.status) { store.setStatus(taskId: task.id, statusID: match.id) }
        }
        for item in items {
            var task = find(item.title)!
            if task.meta.isEmpty { task.meta = item.text }
            if task.assignee == nil { task.assignee = item.assignee }
            task.setType(item.type)
            task.parentID = item.parent.flatMap { find($0)?.id }
            store.update(task)
        }
        for (title, kind, other) in links {
            var task = find(title)!
            let id = find(other)!.id
            var current = TaskLinks(of: task, among: store.tasks)
            guard !TaskLinkKind.allCases.contains(where: { current[$0].contains(id) }) else { continue }
            current.set(kind, id)
            let others = try current.apply(to: &task, among: store.tasks)
            store.update(task); others.forEach(store.update)
        }
        try attach(to: store)
    }

    private static func attach(to store: Store) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("foglio-samples-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let cover = NSImage(size: NSSize(width: 480, height: 320), flipped: false) { rect in
            NSGradient(starting: .systemOrange, ending: .systemPink)!.draw(in: rect, angle: 60)
            NSColor.white.withAlphaComponent(0.85).setFill()
            NSBezierPath(ovalIn: NSRect(x: 180, y: 100, width: 120, height: 120)).fill()
            return true
        }
        let png = NSBitmapImageRep(data: cover.tiffRepresentation!)!.representation(using: .png, properties: [:])!
        let files: [(String, String, Data)] = [
            (launch, "Spring cover.png", png),
            (launch, "Launch checklist.txt", Data("Freeze on Tuesday.\nCheck all six pages.\nPublish on Wednesday at 9:00.\n".utf8)),
            (proofs, "Paper order.csv", Data("Paper,Weight,Sheets\nCotton,300 g,120\nUncoated,120 g,800\n".utf8)),
            (shipping, "Carrier prices.csv", Data("Carrier,0.5 kg,1 kg,5 kg\nNorth Post,4.20,5.10,9.80\nParcel Line,3.90,5.40,8.60\n".utf8))
        ]
        let empty = Set(store.tasks.filter { ($0.attachments ?? []).isEmpty }.map(\.label))
        for (title, name, data) in files where empty.contains(title) {
            let file = folder.appendingPathComponent(name)
            try data.write(to: file)
            var task = store.tasks.first { $0.label == title }!
            task.attachments = (task.attachments ?? []) + (try store.copyAttachments([file]))
            store.update(task)
        }
    }
}
