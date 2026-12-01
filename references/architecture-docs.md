# Project architecture documents

Use `# {Project name}: Architecture` for a project overview and `# {Project name}: {Subsystem}` for a subsystem document. A separately named subproject uses its own name in the overview title.

Put a short summary directly below the H1. Describe what the project or subsystem does, who uses it, and what works today.

Use these three second-level headings, in order, for each complete project or subproject architecture document. Choose the subsections that fit the project. If a section has no entries, a line such as “No known gaps recorded” is enough.

Describe what exists, concisely. Leave out what the project lacks, has removed, or never built, along with its history and the reasons for an absence; a missing piece the reader needs is a known gap or a roadmap item. A constraint the code keeps, such as a boundary it never crosses, is current behavior and stays.

## Reference

Start with a documentation map. For each kind of change, point to the owning section or file and say what the reader will find there. Include the standards and skills that apply to that work. Link to the relevant heading when a document covers several topics.

Describe the implementation by responsibility. Name the entry points, shared contracts, existing code a caller should reuse, and checks that verify those contracts. Link to specific source, configuration, and tests. Keep each fact with its owner so changes need one edit.

One document can cover a small project. In a larger project or monorepo, a parent can own shared contracts and link to complete child architecture docs by subsystem. Each child owns its implementation details. Route readers from the parent map to both the shared contract and the child when a task needs both. Keep links one-way from architecture to its detailed docs, source, tests, and configuration. Omit backlinks from those files. Entry-point instructions and executable prompts can cite the sections an agent must read. A focused rules index or command guide can keep its own format. For a task within one subsystem, follow only its route. For a change across a boundary, also read the contract and the sections on the affected sides.

## Known gaps

Record observed bugs and limitations. Describe what happens, under which conditions, and where to start investigating. Include a reproduction, source, test, or issue link when available. Link to a planned fix if one exists. Remove or narrow the gap after verifying the fix.

## Roadmap

Keep each proposed feature or improvement to its intended outcome. Record an idea here when asked. Mark decisions already made, work explicitly deferred, and questions left open. Leave implementation details for the work itself. Link an existing prompt or issue if it owns the details. An idea can stand on its own.

When part of an item ships, verify it, describe the delivered behavior in its owning Reference subsection, and keep only the remaining outcome here. Remove the entry when complete and update any affected Known gaps.
