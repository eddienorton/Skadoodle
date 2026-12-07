# SIN history, as Eddie tells it

Personal project, not YoNYC. Told by Eddie on Dec 7 2026, around 1:30 AM. Add to this as he tells more.

## Computer Peas (~2000 to 2011)
- Eddie's first table shuffleboard software, an Excel VBA tournament manager. It was written before Facebook, and before shuffleboard players were really online.
- It took ~3 years to build (roughly 2000–2003), and it was a beast.
- His years-long quest was to get every tournament director using it, which turned out to be impossible.
- It had a button to submit a tournament to a central server (Eddie), archaic by today's standards.
- The "View Peas File" item in SIN's menu is a descendant.

## Kansas City, 2011
- Eddie ran one of the biggest table shuffleboard tournaments to date: the Kansas City Shootout (it had that name every year), with TV news there.
- SIN's record of it: "KC Shootout", Harrah's North, Kansas City MO, May 5–11 2012 (Eddie remembered 2011; it was annual, so both may exist). Its divisions: Division 1/2 Draw Partners, Pro Singles (1st Jim Payne, 2nd Bobby Voorhis, 3rd Mike Taylor), Division 1 Singles (1st Jesse Lainhart), etc. The results are text names, and they feed every player's "Place Finishes" through the name-matching (nicknames and misspellings handled). Eddie: "looking back… I regretted it but… it still freaking works."
- Will Hudson of Hudson Shuffleboard financed it. It cost him a fortune and lost money despite the big crowd, and he never did it again.
- Computer Peas ran the whole event: sign-up through management, with charts on big-screen TVs, fully automated.
- It was a major hit, but Eddie knew the Excel VBA version was done. It needed to be rewritten, internet-based, for modern devices.

## BracketNet (2013)
- An iOS-only tournament management app: the iPhone/iPad version of Peas.
- It went nowhere, for two reasons. About 80% of players had (cheaper) Android phones, by Eddie's guess. And phone and iPad screens are too small for running a tournament: management needs a huge screen, though clients can view on a phone.

## SIN (2014–15 onward; the database shows its first tournament entered Feb 10 2013)
- Eddie started it out of boredom: a repository of everything in table shuffleboard (stats, photos, etc.), meant as "the Facebook for table shuffleboard".
- The key shift was to stop trying to make everyone use one tournament app. SIN didn't care what a director used: markers, Mylar charts, pen and paper, calculators, Excel, or off-the-shelf bracket software from other sports.
- Instead it offered a data-entry UI that made entering results as easy as possible: shuffleboard-savvy "intellitype" with the Bowers player dictionary as autofill.
- Anyone in the community could enter results, photos, anything (the honor system). It grew and grew.
- Jackie Imus (JS Imus) became, by far, the person who entered the most tournaments. Entering tournament winners is how each player's record builds up its tournament stats.

## Two parallel systems (why the architecture looks odd)
- **Original results entry stored TEXT, not IDs.** You typed names into each place slot (1st, 2nd, …) with autofill from the Bowers list, and SIN saved the text strings. Player stats are cross-referenced by pattern-matching those names. It's inefficient and wouldn't scale, but table shuffleboard is tiny, so it didn't matter. Eddie's principle was "garbage in, I'll make sense of it"; easy entry came first.
- **~2018: Computer Peas rebuilt inside SIN** (jQuery). Running tournaments needs real IDs, so Eddie built an ID-linked system with heavy cross-referencing.
- The result is two parallel systems in the database: one clean and ID-linked, and one a web of text resolved by pattern matching. Eddie: "I think I've forgotten more than I remember."
- **The unfinished crossover:** Eddie came to hate the type-anything-and-match-later approach, so he built a player-ID scheme that generated IDs on the fly, invisibly to whoever was entering data. It worked great, but he never finished moving the old text data over to it. Its tables sit (unused) in the DB. Eddie: "this thing was a beast."
- **Implication for any data work (fun facts, stats):** tournament results from the text side need name matching (aliases, typos, "Jr.", married names). ID-linked data covers only the newer, tournament-run side.

## People
- Butch Thomas: a huge fan of all Eddie's shuffleboard software and "the nicest dude in the world". He died a few years ago (around 2021). He threw 45,891 of the 54,977 Coin Toss flips ever made, and has his own coin (heads: his face; tails: a peacock made of joints).
- Jackie Imus: the top tournament data-entry volunteer.

## Coding habits
- "xxx" in the code was Eddie's search-me-later marker, a TODO.
