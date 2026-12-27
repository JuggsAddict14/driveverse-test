import Testing
@testable import DriveVerse

@Suite struct LRCParserTests {
    @Test func basicLine() {
        let lines = LRCParser.parse("[00:12.34]Hello world")
        #expect(lines == [LRCLine(timeMs: 12_340, text: "Hello world")])
    }

    @Test func multipleTagsPerLine() {
        let lines = LRCParser.parse("""
        [00:10.00][00:45.00]Chorus line
        [00:20.00]Verse line
        """)
        #expect(lines == [
            LRCLine(timeMs: 10_000, text: "Chorus line"),
            LRCLine(timeMs: 20_000, text: "Verse line"),
            LRCLine(timeMs: 45_000, text: "Chorus line"),
        ])
    }

    @Test func positiveOffsetShiftsEarlier() {
        let lines = LRCParser.parse("""
        [offset:+1000]
        [00:10.00]Line
        """)
        #expect(lines == [LRCLine(timeMs: 9_000, text: "Line")])
    }

    @Test func negativeOffsetShiftsLater() {
        let lines = LRCParser.parse("""
        [offset:-500]
        [00:10.00]Line
        """)
        #expect(lines == [LRCLine(timeMs: 10_500, text: "Line")])
    }

    @Test func offsetClampsAtZero() {
        let lines = LRCParser.parse("""
        [offset:+5000]
        [00:03.00]Early line
        """)
        #expect(lines == [LRCLine(timeMs: 0, text: "Early line")])
    }

    @Test func outOfOrderTimestampsAreSorted() {
        let lines = LRCParser.parse("""
        [00:30.00]Third
        [00:10.00]First
        [00:20.00]Second
        """)
        #expect(lines.map(\.text) == ["First", "Second", "Third"])
        #expect(lines.map(\.timeMs) == [10_000, 20_000, 30_000])
    }

    @Test func metadataTagsIgnored() {
        let lines = LRCParser.parse("""
        [ar:Queen]
        [ti:Bohemian Rhapsody]
        [al:A Night at the Opera]
        [length:05:55]
        [by:someone]
        [00:01.00]Is this the real life
        """)
        #expect(lines == [LRCLine(timeMs: 1_000, text: "Is this the real life")])
    }

    @Test func emptyTextLinesStripped() {
        let lines = LRCParser.parse("""
        [00:05.00]
        [00:06.00]
        [00:07.00]Real text
        """)
        #expect(lines == [LRCLine(timeMs: 7_000, text: "Real text")])
    }

    @Test func fractionalDigitVariants() {
        #expect(LRCParser.parse("[01:02.5]X") == [LRCLine(timeMs: 62_500, text: "X")])
        #expect(LRCParser.parse("[01:02.50]X") == [LRCLine(timeMs: 62_500, text: "X")])
        #expect(LRCParser.parse("[01:02.500]X") == [LRCLine(timeMs: 62_500, text: "X")])
        #expect(LRCParser.parse("[01:02]X") == [LRCLine(timeMs: 62_000, text: "X")])
    }

    @Test func colonFractionSeparator() {
        #expect(LRCParser.parse("[00:10:50]X") == [LRCLine(timeMs: 10_500, text: "X")])
    }

    @Test func nonTaggedLinesIgnored() {
        let lines = LRCParser.parse("""
        Just some stray text
        [00:10.00]Actual lyric
        """)
        #expect(lines == [LRCLine(timeMs: 10_000, text: "Actual lyric")])
    }

    @Test func emptyInput() {
        #expect(LRCParser.parse("") == [])
        #expect(LRCParser.parse("[ar:Nobody]") == [])
    }

    @Test func enhancedLRCProducesWordTimings() {
        let lines = LRCParser.parse("[00:10.00]<00:10.00>Hello <00:10.80>world")
        #expect(lines.count == 1)
        #expect(lines[0].timeMs == 10_000)
        #expect(lines[0].text == "Hello world")
        #expect(lines[0].words == [
            LRCWord(timeMs: 10_000, text: "Hello "),
            LRCWord(timeMs: 10_800, text: "world"),
        ])
    }

    @Test func plainLRCLeavesWordsEmpty() {
        let lines = LRCParser.parse("[00:01.00]Hello world")
        #expect(lines[0].words.isEmpty)
    }

    @Test func enhancedLRCMultiTimestampShiftsWords() {
        let lines = LRCParser.parse("""
        [00:10.00][00:50.00]<00:10.00>Hello <00:10.80>world
        """)
        #expect(lines.count == 2)
        #expect(lines[1].timeMs == 50_000)
        #expect(lines[1].words.map(\.timeMs) == [50_000, 50_800])
    }

    @Test func enhancedLRCHonoursOffset() {
        let lines = LRCParser.parse("""
        [offset:+1000]
        [00:10.00]<00:10.00>Hello <00:10.80>world
        """)
        #expect(lines[0].timeMs == 9_000)
        #expect(lines[0].words.map(\.timeMs) == [9_000, 9_800])
    }
}

@Suite struct TTMLParserTests {
    @Test func parsesParagraphAndWordTimings() {
        let xml = """
        <tt xmlns="http://www.w3.org/ns/ttml"><body><div>
        <p begin="00:00:10.000" end="00:00:13.000"><span begin="00:00:10.000">Hello</span> <span begin="00:00:11.000">world</span></p>
        <p begin="13.5s" end="15s">Plain line</p>
        </div></body></tt>
        """
        let lines = TTMLParser.parse(xml)
        #expect(lines.count == 2)
        #expect(lines[0].timeMs == 10_000)
        #expect(lines[0].endMs == 13_000)
        #expect(lines[0].text == "Hello world")
        #expect(lines[0].words == [
            LRCWord(timeMs: 10_000, text: "Hello "),
            LRCWord(timeMs: 11_000, text: "world"),
        ])
        #expect(lines[1].timeMs == 13_500)
        #expect(lines[1].endMs == 15_000)
        #expect(lines[1].text == "Plain line")
        #expect(lines[1].words.isEmpty)
    }

    @Test func parsesClockFormats() {
        #expect(TTMLParser.clockMs("13.5") == 13_500)
        #expect(TTMLParser.clockMs("13.5s") == 13_500)
        #expect(TTMLParser.clockMs("01:02.500") == 62_500)
        #expect(TTMLParser.clockMs("01:02:03.250") == 3_723_250)
        #expect(TTMLParser.clockMs("") == nil)
    }

    @Test func durationIsRelativeToParagraphBegin() {
        let lines = TTMLParser.parse("<tt><body><p begin=\"00:00:10.000\" dur=\"5s\">Held</p></body></tt>")
        #expect(lines.count == 1)
        #expect(lines[0].endMs == 15_000)
    }

    @Test func mixedTimedAndUntimedTextIsPreserved() {
        let xml = """
        <tt><body><p begin="10s" end="13s">Hello <span begin="10.5s">world</span> again</p></body></tt>
        """
        let lines = TTMLParser.parse(xml)
        #expect(lines.count == 1)
        #expect(lines[0].text == "Hello world again")
        #expect(lines[0].words == [
            LRCWord(timeMs: 10_000, text: "Hello "),
            LRCWord(timeMs: 10_500, text: "world "),
            LRCWord(timeMs: 10_500, text: "again"),
        ])
    }

    @Test func malformedXMLReturnsNoLines() {
        #expect(TTMLParser.parse("<tt><body><p begin=\"00:01.00\">unterminated").isEmpty)
    }
}

@Suite struct RichLyricsParserTests {
    @Test func lrcMetadataWritersAndMarkerLines() {
        let raw = """
        [ti:Signal]
        [au:Jane Doe; John Roe]
        [length:00:45.00]
        [00:01.00]Hello world
        [00:05.00]♪
        [00:10.00]Final line
        """
        let doc = RichLyricsParser.parseLRC(raw)
        #expect(doc?.format == .lrc)
        #expect(doc?.durationMs == 45_000)
        #expect(doc?.writers == ["Jane Doe", "John Roe"])
        #expect(doc?.timingLabel == "LRC · Line sync")
        #expect(doc?.hasInstrumental == true)
        #expect(doc?.realWordLineCount == 0)
        let events = doc?.events ?? []
        #expect(events.count == 3)
        #expect(events[0].kind == .line)
        #expect(events[0].text == "Hello world")
        #expect(events[0].endMs == 5_000)
        #expect(events[1].kind == .instrumental)
        #expect(events[1].timeMs == 5_000)
        #expect(events[1].endMs == 10_000)
        #expect(events[2].kind == .line)
        #expect(events[2].text == "Final line")
        #expect(events[2].endMs == 45_000)
    }

    @Test func lrcFallsBackToArtistForWriters() {
        let doc = RichLyricsParser.parseLRC("[00:01.00]Line", fallbackArtist: "Demo Artist")
        #expect(doc?.writers == ["Demo Artist"])
        let unknown = RichLyricsParser.parseLRC("[00:01.00]Line", fallbackArtist: "Unknown Artist")
        #expect(unknown?.writers == [])
    }

    @Test func lrcxPairedTTTokensBecomeWordTimingsAndGaps() {
        let raw = """
        [ti:Open Signal]
        [ar:Demo Artist]
        [length:30.00]
        [00:00.00]• • •
        [tt]<0,0><1000,0>
        [00:04.00]Hello there
        [tt]<0,0><500,6><1000,11>
        [00:08.00]Next line
        [tt]<0,0><2000,9>
        """
        let doc = RichLyricsParser.parseLRCX(raw)
        #expect(doc?.format == .lrcx)
        #expect(doc?.durationMs == 30_000)
        #expect(doc?.timingLabel == "LRCX · Word sync")
        #expect(doc?.realWordLineCount == 2)
        #expect(doc?.hasInstrumental == true)
        let events = doc?.events ?? []
        // marker 0–1 s, inferred gap 1–4 s, line 4–5 s, gap 5–8 s,
        // line 8–10 s, trailing gap 10–30 s.
        #expect(events.count == 6)
        #expect(events[0].kind == .instrumental)
        #expect(events[0].endMs == 1_000)
        #expect(events[1].kind == .instrumental)
        #expect(events[1].timeMs == 1_000)
        #expect(events[1].endMs == 4_000)
        #expect(events[2].text == "Hello there")
        #expect(events[2].words.map(\.text) == ["Hello", "there"])
        #expect(events[2].words.map(\.timeMs) == [4_000, 4_500])
        #expect(events[2].words.compactMap(\.endMs) == [4_500, 5_000])
        #expect(events[3].kind == .instrumental)
        #expect(events[4].text == "Next line")
        #expect(events[4].words.map(\.text) == ["Next line"])
        #expect(events[5].kind == .instrumental)
        #expect(events[5].timeMs == 10_000)
        #expect(events[5].endMs == 30_000)
    }

    @Test func ttmlBackgroundDuetAndExplicitInstrumental() {
        let xml = """
        <tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata" xmlns:itunes="http://music.apple.com/lyric-ttml-internal">
        <head><ttm:agent xml:id="v1"/><ttm:agent xml:id="v2"/></head>
        <body>
        <div begin="00:00:00.000" end="00:00:05.000" itunes:song-part="Instrumental"/>
        <div>
        <p begin="00:00:05.000" end="00:00:08.000" agent="v1"><span begin="00:00:05.000">Hello</span> <span begin="00:00:06.000">world</span><span ttm:role="x-bg" begin="00:00:07.000" end="00:00:08.000"><span begin="00:00:07.000">(oh</span> <span begin="00:00:07.400">yeah)</span></span></p>
        <p begin="00:00:08.000" end="00:00:10.000" agent="v2"><span begin="00:00:08.000">Right</span></p>
        </div>
        </body></tt>
        """
        let doc = RichLyricsParser.parseTTML(xml)
        #expect(doc?.format == .ttml)
        #expect(doc?.hasBackground == true)
        #expect(doc?.hasInstrumental == true)
        #expect(doc?.timingLabel == "TTML · Word sync")
        let events = doc?.events ?? []
        #expect(events.count == 3)
        #expect(events[0].kind == .instrumental)
        #expect(events[0].timeMs == 0)
        #expect(events[0].endMs == 5_000)
        #expect(events[1].text == "Hello world")
        #expect(events[1].words.map(\.text) == ["Hello", "world"])
        #expect(events[1].words.map(\.timeMs) == [5_000, 6_000])
        #expect(events[1].words.compactMap(\.endMs) == [6_000, 8_000])
        #expect(events[1].side == .left)
        #expect(events[1].duet)
        #expect(events[1].background?.text == "(oh yeah)")
        #expect(events[1].background?.words.map(\.text) == ["(oh", "yeah)"])
        #expect(events[1].background?.words.map(\.timeMs) == [7_000, 7_400])
        #expect(events[1].background?.startMs == 7_000)
        #expect(events[1].background?.endMs == 8_000)
        #expect(events[2].text == "Right")
        #expect(events[2].side == .right)
        #expect(events[2].duet)
    }

    @Test func ttmlUntimedChildSpanKeepsTimedParentText() {
        let xml = """
        <tt><body><p begin="1s" end="3s"><span begin="1s">Hello <span>big</span></span></p></body></tt>
        """
        let doc = RichLyricsParser.parseTTML(xml)
        let line = doc?.lines.first
        #expect(line?.text == "Hello big")
        #expect(line?.words.map(\.text) == ["Hello", "big"])
        #expect(line?.words.map(\.timeMs) == [1_000, 1_000])
    }

    @Test func ttmlTimedNestedSpanOnlyEmitsTimedLeaf() {
        let xml = """
        <tt><body><p begin="1s" end="3s"><span begin="1s">Hello <span begin="1.5s">world</span></span></p></body></tt>
        """
        let doc = RichLyricsParser.parseTTML(xml)
        let line = doc?.lines.first
        // Lab parity: a span with a timed descendant is not itself emitted;
        // only the timed leaf contributes words.
        #expect(line?.text == "world")
        #expect(line?.words.map(\.text) == ["world"])
        #expect(line?.words.map(\.timeMs) == [1_500])
    }

    @Test func ttmlMixedSyncLabelAndDurationTrailingGap() {
        let xml = """
        <tt dur="30s"><body><div>
        <p begin="1s" end="3s"><span begin="1s">Word</span> <span begin="2s">timed</span></p>
        <p begin="4s" end="6s">Plain line</p>
        </div></body></tt>
        """
        let doc = RichLyricsParser.parseTTML(xml)
        #expect(doc?.timingLabel == "TTML · Mixed sync")
        #expect(doc?.durationMs == 30_000)
        let events = doc?.events ?? []
        #expect(events.count == 3)
        #expect(events[0].kind == .line)
        #expect(events[1].kind == .line)
        #expect(events[1].text == "Plain line")
        #expect(events[1].words.isEmpty)
        #expect(events[2].kind == .instrumental)
        #expect(events[2].timeMs == 6_000)
        #expect(events[2].endMs == 30_000)
    }

    @Test func detectsFormats() {
        #expect(RichLyricsParser.detectFormat(filename: nil, raw: "[00:01.00]Hi") == .lrc)
        #expect(RichLyricsParser.detectFormat(filename: nil, raw: "[00:01.00]Hi\n[tt]<0,0>") == .lrcx)
        #expect(RichLyricsParser.detectFormat(filename: nil, raw: "<tt><body></body></tt>") == .ttml)
        #expect(RichLyricsParser.detectFormat(filename: "notes.txt", raw: "plain") == .txt)
        #expect(RichLyricsParser.parse(raw: "plain", format: .txt) == nil)
    }
}

@Suite struct LyricTokenizerTests {
    @Test func splitsEnglishWordsKeepingSpaces() {
        #expect(LyricTokenizer.tokens(from: "Hello world") == ["Hello ", "world"])
        #expect(LyricTokenizer.tokens(from: "Hello world").joined() == "Hello world")
    }

    @Test func splitsCJKPerCharacter() {
        #expect(LyricTokenizer.tokens(from: "你好世界") == ["你", "好", "世", "界"])
        #expect(LyricTokenizer.tokens(from: "你好 world").joined() == "你好 world")
    }

    @Test func punctuationDoesNotGetLeadingSpace() {
        #expect(LyricTokenizer.needsSpace(between: "o", and: ",") == false)
        #expect(LyricTokenizer.needsSpace(between: "o", and: "w") == true)
        #expect(LyricTokenizer.needsSpace(between: "你", and: "w") == false)
    }
}
