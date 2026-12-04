import Testing
@testable import SpecKit

@Suite struct ScenarioParserTests {
    func parse(_ text: String) throws -> [Scenario] {
        try ScenarioParser.parse(text, file: "test.scenario")
    }

    func parseError(_ text: String) -> ParseError? {
        do {
            _ = try parse(text)
            return nil
        } catch let error as ParseError {
            return error
        } catch {
            return nil
        }
    }

    @Test func fullScenario() throws {
        let scenarios = try parse("""
            # a comment
            SCENARIO Connect to a visible radio
            TAGS hardware slow
            GIVEN radio
              device name=MeshCore-Base key=a1b2c3
              contact Rocca type=repeater path=0 lat=10.5 lon=20.5
            GIVEN app disconnected

            WHEN radio visible MeshCore-Base
            WHEN user connects MeshCore-Base
            THEN status
              Connected to MeshCore-Base
            THEN device
              name  MeshCore-Base
              key  *
            """)

        #expect(scenarios.count == 1)
        let s = try #require(scenarios.first)
        #expect(s.title == "Connect to a visible radio")
        #expect(s.line == 2)
        #expect(s.tags == ["hardware", "slow"])
        #expect(s.app == .disconnected)
        #expect(s.radio == RadioSetup(
            device: DeviceSetup(name: "MeshCore-Base", key: "a1b2c3"),
            contacts: [ContactSetup(name: "Rocca", type: .repeater, path: 0, latitude: 10.5, longitude: 20.5)]
        ))
        #expect(s.steps == [
            Step(line: 9, kind: .radio(.visible("MeshCore-Base"))),
            Step(line: 10, kind: .user(.connects("MeshCore-Base"))),
            Step(line: 11, kind: .then(.status, expected: ["Connected to MeshCore-Base"])),
            Step(line: 13, kind: .then(.device, expected: ["name  MeshCore-Base", "key  *"])),
        ])
    }

    @Test func queuedChannelMessage() throws {
        let s = try parse("SCENARIO x\nGIVEN radio\n  queued channel message from=Marco \"anyone around?\"\n")
        #expect(s[0].radio?.queuedChannelMessages == [QueuedMessage(from: "Marco", text: "anyone around?")])
    }

    @Test func receptionVocabulary() throws {
        let s = try parse("""
            SCENARIO x
            GIVEN radio
              device name=A key=a1 freq=869.495
              contact R type=repeater path=0 heard=45m
              contact G type=companion path=2 heard=3d
              contact H type=room path=1 heard=2h
            WHEN radio hears packet snr=-12.5
            WHEN time passes 11 min
            THEN reception
            THEN last heard
            """)[0]
        #expect(s.radio?.device == DeviceSetup(name: "A", key: "a1", frequencyMHz: 869.495))
        #expect(s.radio?.contacts.map(\.heardSecondsAgo) == [2700, 259_200, 7200])
        #expect(s.steps.map(\.kind) == [
            .radio(.hearsPacket(snr: -12.5)), .timePasses(seconds: 660),
            .then(.reception, expected: []), .then(.lastHeard, expected: []),
        ])
    }

    @Test func channelVocabulary() throws {
        let s = try parse("""
            SCENARIO x
            GIVEN radio
              channel 3 #demo
            WHEN user opens chat channel #demo
            WHEN radio channel message from=Marco "hi" channel=#demo
            THEN chat channel #demo
            THEN channels
            """)[0]
        #expect(s.radio?.channels == [ChannelSetup(slot: 3, name: "#demo")])
        #expect(s.steps.map(\.kind) == [
            .user(.opensChat(.channel("#demo"))),
            .radio(.channelMessage(from: "Marco", text: "hi", channel: "#demo")),
            .then(.chat(.channel("#demo")), expected: []),
            .then(.channels, expected: []),
        ])
    }

    @Test func messageDetailsVocabulary() throws {
        let s = try parse("""
            SCENARIO x
            WHEN radio hears public message from=Marco "ciao" via=Colle,Rocca snr=-3.5 channel=#demo
            WHEN radio hears public message from=Marco "ciao"
            WHEN radio message from=Giulia "ciao" hops=2 snr=5.0
            WHEN radio message from=Giulia "ciao" route=direct
            THEN message details public channel
            THEN message details channel #demo
            THEN message details Giulia
            """)[0]
        #expect(s.steps.map(\.kind) == [
            .radio(.hearsPublicMessage(from: "Marco", text: "ciao", via: ["Colle", "Rocca"], snr: -3.5, channel: "#demo")),
            .radio(.hearsPublicMessage(from: "Marco", text: "ciao", via: [])),
            .radio(.message(from: "Giulia", text: "ciao", hops: 2, snr: 5.0)),
            .radio(.message(from: "Giulia", text: "ciao", directRoute: true)),
            .then(.messageDetails(.publicChannel), expected: []),
            .then(.messageDetails(.channel("#demo")), expected: []),
            .then(.messageDetails(.contact("Giulia")), expected: []),
        ])
    }

    @Test func environmentVocabulary() throws {
        let s = try parse("""
            SCENARIO x
            GIVEN radio
              device name=A key=a1 lat=10.0 lon=20.5
            THEN direct repeaters
            THEN farthest
            THEN activity
            """)[0]
        #expect(s.radio?.device == DeviceSetup(name: "A", key: "a1", latitude: 10.0, longitude: 20.5))
        #expect(s.steps.map(\.kind) == [
            .then(.directRepeaters, expected: []), .then(.farthest, expected: []), .then(.activity, expected: []),
        ])
    }

    @Test func discoveryVocabulary() throws {
        let s = try parse("""
            SCENARIO x
            WHEN user discovers nearby repeaters
            WHEN radio discovery answer from=Rocca heard-me=-6.5 snr=-8.0
            WHEN radio overhears discovery answer from=Rocca heard-me=1.0 snr=2.0
            THEN discovery
            """)[0]
        #expect(s.steps.map(\.kind) == [
            .user(.discoversRepeaters),
            .radio(.discoveryAnswer(from: "Rocca", heardMe: -6.5, snr: -8.0, mine: true)),
            .radio(.discoveryAnswer(from: "Rocca", heardMe: 1.0, snr: 2.0, mine: false)),
            .then(.discovery, expected: []),
        ])
    }

    @Test func airtimeVocabulary() throws {
        let s = try parse("""
            SCENARIO x
            GIVEN radio
              airtime tx=100 rx=1000
            WHEN radio airtime tx=136 rx=1360
            THEN airtime
            """)[0]
        #expect(s.radio?.airtime == Airtime(tx: 100, rx: 1000))
        #expect(s.steps.map(\.kind) == [.radio(.airtime(Airtime(tx: 136, rx: 1360))), .then(.airtime, expected: [])])
    }

    @Test func packetsVocabulary() throws {
        let s = try parse("""
            SCENARIO x
            WHEN radio advert Sole type=companion path=2 via=Colle,Rocca
            WHEN radio hears packet snr=1.0 to=me
            WHEN radio hears public message from=Marco "ciao" via=Rocca scoped=yes
            THEN packets
            """)[0]
        #expect(s.steps.map(\.kind) == [
            .radio(.advert(AdvertSetup(name: "Sole", type: .companion, path: 2, via: ["Colle", "Rocca"]))),
            .radio(.hearsPacket(snr: 1.0, toMe: true)),
            .radio(.hearsPublicMessage(from: "Marco", text: "ciao", via: ["Rocca"], scoped: true)),
            .then(.packets, expected: []),
        ])
    }

    @Test func nodeVocabulary() throws {
        let s = try parse("""
            SCENARIO x
            GIVEN radio
              contact Giulia type=companion path=2 via=Colle,Rocca
            THEN node Giulia
            """)[0]
        #expect(s.radio?.contacts.first?.via == ["Colle", "Rocca"])
        #expect(s.steps.map(\.kind) == [.then(.node("Giulia"), expected: [])])
    }

    @Test func messageTimesVocabulary() throws {
        let s = try parse("SCENARIO x\nTHEN message times public channel\nTHEN message times channel #demo\nTHEN message times Giulia\n")[0]
        #expect(s.steps.map(\.kind) == [
            .then(.messageTimes(.publicChannel), expected: []), .then(.messageTimes(.channel("#demo")), expected: []),
            .then(.messageTimes(.contact("Giulia")), expected: []),
        ])
    }

    @Test func pathVocabulary() throws {
        let s = try parse("SCENARIO x\nTHEN path of last message public channel\nTHEN path of last message channel #demo\nTHEN path of packet 2\n")[0]
        #expect(s.steps.map(\.kind) == [
            .then(.pathOfLastMessage(.publicChannel), expected: []), .then(.pathOfLastMessage(.channel("#demo")), expected: []),
            .then(.pathOfPacket(2), expected: []),
        ])
    }

    @Test func historyVocabulary() throws {
        let s = try parse("""
            SCENARIO x
            WHEN user keeps history of channel #demo
            WHEN user keeps history of public channel
            WHEN user deletes history of Giulia
            WHEN user restarts the app
            THEN chat Giulia
            """)[0]
        #expect(s.steps.map(\.kind) == [
            .user(.keepsHistory(.channel("#demo"))), .user(.keepsHistory(.publicChannel)),
            .user(.deletesHistory(.contact("Giulia"))), .user(.restartsApp), .then(.chat(.contact("Giulia")), expected: []),
        ])
    }

    @Test func spotFinderVocabulary() throws {
        let s = try parse("""
            SCENARIO x
            GIVEN radio
              packets received=100 errors=5
            WHEN user opens spot finder
            WHEN radio packets received=140 errors=7
            WHEN time passes 3 s
            WHEN user closes spot finder
            THEN spot finder
            """)[0]
        #expect(s.radio?.packets == PacketCounters(received: 100, errors: 5))
        #expect(s.steps.map(\.kind) == [
            .user(.opensSpotFinder), .radio(.packets(PacketCounters(received: 140, errors: 7))), .timePasses(seconds: 3),
            .user(.closesSpotFinder), .then(.spotFinder, expected: []),
        ])
    }

    @Test func idSizeVocabulary() throws {
        let s = try parse("""
            SCENARIO x
            GIVEN radio
              contact Monte type=repeater path=2 via=Colle,Rocca ids=3 bytes
            WHEN radio hears public message from=Marco "ciao" via=Colle ids=2 bytes snr=1.0
            THEN packets
            """)[0]
        #expect(s.radio?.contacts.first?.idSize == 3)
        #expect(s.steps.map(\.kind) == [
            .radio(.hearsPublicMessage(from: "Marco", text: "ciao", via: ["Colle"], snr: 1.0, idSize: 2)),
            .then(.packets, expected: []),
        ])
        #expect(parseError("""
            SCENARIO x
            WHEN radio hears public message from=Marco "ciao" via=Colle ids=4 bytes
            THEN packets
            """) != nil)
    }

    @Test func pingVocabulary() throws {
        let s = try parse("SCENARIO x\nWHEN user pings Rocca\nWHEN radio ping answer snr=-6.5,-8.0\nTHEN ping\n")[0]
        #expect(s.steps.map(\.kind) == [.user(.pings("Rocca")), .radio(.pingAnswer([-6.5, -8.0])), .then(.ping, expected: [])])
        let p = try parse("""
            SCENARIO x
            WHEN user pings path of last message public channel
            WHEN user pings path of last message channel #ciclismo
            WHEN user pings path of last message Giulia
            THEN ping history
            WHEN user finds the weak link
            THEN weak link
            WHEN radio hears my ping snr=6.0,-7.5
            WHEN radio hears someone else's ping snr=1.0
            THEN ping progress
            """)[0]
        #expect(p.steps.map(\.kind) == [
            .user(.pingsPathOfLastMessage(.publicChannel)), .user(.pingsPathOfLastMessage(.channel("#ciclismo"))),
            .user(.pingsPathOfLastMessage(.contact("Giulia"))), .then(.pingHistory, expected: []),
            .user(.findsWeakLink), .then(.weakLink, expected: []),
            .radio(.hearsPing(snrs: [6.0, -7.5], mine: true)), .radio(.hearsPing(snrs: [1.0], mine: false)),
            .then(.pingProgress, expected: []),
        ])
    }

    @Test func mentionVocabulary() throws {
        let s = try parse("""
            SCENARIO x
            WHEN user replies to Marco
            WHEN user types "@Ma"
            WHEN user picks Marco
            WHEN user sends the draft
            THEN draft
            THEN mention suggestions
            THEN mentions of me public channel
            """)[0]
        #expect(s.steps.map(\.kind) == [
            .user(.repliesTo("Marco")), .user(.types("@Ma")), .user(.picks("Marco")), .user(.sendsDraft),
            .then(.draft, expected: []), .then(.mentionSuggestions, expected: []), .then(.mentionsOfMe(.publicChannel), expected: []),
        ])
    }

    @Test func settingsVocabulary() throws {
        let s = try parse("""
            SCENARIO x
            GIVEN radio
              settings airtime=9 share-location=yes max-contacts=4
            WHEN user opens radio settings
            THEN radio settings
            """)[0]
        #expect(s.radio?.settings == SettingsSetup(airtimeFactor: 9, shareLocation: true, maxContacts: 4))
        #expect(s.steps.map(\.kind) == [.user(.opensRadioSettings), .then(.radioSettings, expected: [])])
    }

    @Test func settingChanges() throws {
        let s = try parse("""
            SCENARIO x
            WHEN user applies airtime limit 10%
            WHEN user applies location sharing off
            WHEN user applies transmit power 20 dBm
            WHEN user applies auto-add companions,repeaters up to 2 hops
            WHEN user applies auto-add all
            WHEN user applies path hash size 2 bytes
            WHEN user applies default region it-laz
            WHEN user applies default region none
            THEN radio setting airtime limit
            THEN settings message
            """)[0]
        #expect(s.steps.map(\.kind) == [
            .user(.applies(.airtimeLimit(percent: 10))), .user(.applies(.locationSharing(false))),
            .user(.applies(.transmitPower(dBm: 20))), .user(.applies(.autoAdd(types: ["companions", "repeaters"], upToHops: 2))),
            .user(.applies(.autoAddAll)), .user(.applies(.pathHashSize(bytes: 2))),
            .user(.applies(.defaultRegion("it-laz"))), .user(.applies(.defaultRegion(nil))),
            .then(.radioSetting("airtime limit"), expected: []), .then(.settingsMessage, expected: []),
        ])
    }

    @Test func appliesTogetherAndError() throws {
        let s = try parse("""
            SCENARIO x
            WHEN user applies together location sharing on; path hash size 2 bytes
            THEN error
            """)[0]
        #expect(s.steps.map(\.kind) == [
            .user(.appliesTogether([.locationSharing(true), .pathHashSize(bytes: 2)])), .then(.error, expected: []),
        ])
    }

    @Test func firmwareVocabulary() throws {
        let s = try parse("SCENARIO x\nGIVEN radio\n  device name=A key=a1 firmware=8\nTHEN capabilities\n")[0]
        #expect(s.radio?.device?.firmware == 8)
        #expect(s.steps.map(\.kind) == [.then(.capabilities, expected: [])])
    }

    @Test func advertEchoVocabulary() throws {
        let s = try parse("SCENARIO x\nWHEN radio hears my advert via=Rocca,Colle\nTHEN advert status\n")[0]
        #expect(s.steps.map(\.kind) == [.radio(.hearsMyAdvert(via: ["Rocca", "Colle"])), .then(.advertStatus, expected: [])])
    }

    @Test func echoVocabulary() throws {
        let s = try parse("""
            SCENARIO x
            GIVEN radio
              contact Rocca type=repeater path=0 key=5a
            WHEN radio hears my message "hello mesh" via=Rocca,Colle
            WHEN radio hears public message from=Marco "hi all" via=Rocca
            THEN chat public channel
            """)[0]
        #expect(s.radio?.contacts.first?.key == "5a")
        #expect(s.steps.map(\.kind) == [
            .radio(.hearsMyMessage(text: "hello mesh", via: ["Rocca", "Colle"])),
            .radio(.hearsPublicMessage(from: "Marco", text: "hi all", via: ["Rocca"])),
            .then(.chat(.publicChannel), expected: []),
        ])
    }

    @Test func multipleScenariosInOneFile() throws {
        let scenarios = try parse("""
            SCENARIO One
            GIVEN app connected
            WHEN user disconnects
            THEN status
              Disconnected

            SCENARIO Two
            GIVEN app disconnected
            THEN status
              Disconnected
            """)
        #expect(scenarios.map(\.title) == ["One", "Two"])
        #expect(scenarios[1].line == 7)
    }

    @Test(arguments: [
        ("connects MeshCore-Base", UserAction.connects("MeshCore-Base")),
        ("disconnects", .disconnects),
        ("scans", .scans),
        ("opens chat Giulia", .opensChat(.contact("Giulia"))),
        ("opens chat public channel", .opensChat(.publicChannel)),
        ("sends \"hello from the mesh\"", .sends("hello from the mesh")),
        ("sends advert zero-hop", .sendsAdvert(.zeroHop)),
        ("sends advert flood", .sendsAdvert(.flood)),
        ("opens neighbours", .opensNeighbours),
    ])
    func userActions(text: String, action: UserAction) throws {
        let s = try parse("SCENARIO x\nWHEN user \(text)\nTHEN status\n")
        #expect(s[0].steps.first?.kind == .user(action))
    }

    @Test(arguments: [
        ("visible MeshCore-Base", RadioEvent.visible("MeshCore-Base")),
        ("disconnects", .disconnects),
        ("advert Colle type=repeater path=1 snr=4.0",
         .advert(AdvertSetup(name: "Colle", type: .repeater, path: 1, snr: 4.0))),
        ("advert Giulia type=companion path=1",
         .advert(AdvertSetup(name: "Giulia", type: .companion, path: 1))),
        ("message from=Giulia \"are you there?\"", .message(from: "Giulia", text: "are you there?")),
        ("channel message from=Marco \"hi!\"", .channelMessage(from: "Marco", text: "hi!")),
        ("delivery ack hello from the mesh", .deliveryAck("hello from the mesh")),
        ("path learned Giulia path=1", .pathLearned(name: "Giulia", path: 1)),
    ])
    func radioEvents(text: String, event: RadioEvent) throws {
        let s = try parse("SCENARIO x\nWHEN radio \(text)\nTHEN status\n")
        #expect(s[0].steps.first?.kind == .radio(event))
    }

    @Test(arguments: [
        ("status", Projection.status),
        ("devices", .devices),
        ("device", .device),
        ("contacts", .contacts),
        ("neighbours", .neighbours),
        ("chat Giulia", .chat(.contact("Giulia"))),
        ("chat public channel", .chat(.publicChannel)),
        ("radio receives", .radioReceives),
        ("frame log", .frameLog),
    ])
    func projections(text: String, projection: Projection) throws {
        let s = try parse("SCENARIO x\nTHEN \(text)\n")
        #expect(s[0].steps == [Step(line: 2, kind: .then(projection, expected: []))])
    }

    @Test func emptyThenFollowedByAnotherThen() throws {
        let s = try parse("""
            SCENARIO x
            WHEN user opens neighbours
            THEN neighbours
            THEN contacts
              Rocca  repeater  path 1
            """)
        #expect(s[0].steps.dropFirst().map(\.kind) == [
            .then(.neighbours, expected: []),
            .then(.contacts, expected: ["Rocca  repeater  path 1"]),
        ])
    }

    @Test func whenWithoutThenIsAnError() {
        let error = parseError("""
            SCENARIO x
            WHEN user disconnects
            THEN status
              Disconnected
            WHEN radio visible MeshCore-Base
            """)
        #expect(error == ParseError(file: "test.scenario", line: 5, message: "WHEN is not followed by a THEN"))
    }

    @Test(arguments: [
        ("SCENARIO x\nWHEN user dances\nTHEN status", 2),
        ("SCENARIO x\nWHEN radio explodes\nTHEN status", 2),
        ("SCENARIO x\nWHEN someone connects X\nTHEN status", 2),
        ("SCENARIO x\nTHEN battery", 2),
        ("SCENARIO x\nGIVEN weather sunny", 2),
        ("SCENARIO x\nEXPECT status", 2),
        ("WHEN user disconnects", 1),
        ("SCENARIO x\n  indented", 2),
        ("SCENARIO x\nWHEN user sends hello\nTHEN status", 2),
        ("SCENARIO x\nWHEN user sends \"hello\nTHEN status", 2),
        ("SCENARIO x\nWHEN user sends advert sideways\nTHEN status", 2),
        ("SCENARIO x\nGIVEN radio\n  device name=A", 3),
        ("SCENARIO x\nGIVEN radio\n  contact A type=robot path=0", 3),
        ("SCENARIO x\nGIVEN radio\n  contact A type=repeater path=zero", 3),
        ("SCENARIO x\nGIVEN radio\n  contact A type=repeater path=0 colour=red", 3),
        ("SCENARIO x\nWHEN radio message \"no sender\"\nTHEN status", 2),
        ("SCENARIO x\nWHEN radio path learned Giulia\nTHEN status", 2),
        ("SCENARIO x\nWHEN time passes\nTHEN status", 2),
        ("SCENARIO x\nWHEN time passes 2 hours\nTHEN status", 2),
        ("SCENARIO x\nWHEN time passes 0 min\nTHEN status", 2),
        ("SCENARIO x\nWHEN radio hears packet\nTHEN status", 2),
        ("SCENARIO x\nGIVEN radio\n  channel 0 Public", 3),
        ("SCENARIO x\nWHEN radio ping answer snr=-6.5\nTHEN ping", 2),
        ("SCENARIO x\nWHEN radio advert S type=companion path=2 via=A\nTHEN status", 2),
        ("SCENARIO x\nWHEN radio hears packet snr=1 to=you\nTHEN status", 2),
        ("SCENARIO x\nWHEN radio message from=G \"hi\" route=flood\nTHEN status", 2),
        ("SCENARIO x\nWHEN radio message from=G \"hi\" hops=1 route=direct\nTHEN status", 2),
        ("SCENARIO x\nGIVEN radio\n  channel x Club", 3),
        ("SCENARIO x\nWHEN radio hears my message \"hi\"\nTHEN status", 2),
        ("SCENARIO x\nWHEN radio hears my message \"hi\" via=A,,B\nTHEN status", 2),
        ("SCENARIO x\nWHEN radio hears public message \"hi\" via=A\nTHEN status", 2),
        ("SCENARIO x\nGIVEN radio\n  contact A type=repeater path=0 heard=45", 3),
        ("SCENARIO x\nGIVEN radio\n  device name=A key=b freq=high", 3),
    ])
    func invalidInputReportsLine(text: String, line: Int) {
        #expect(parseError(text)?.line == line)
    }
}
