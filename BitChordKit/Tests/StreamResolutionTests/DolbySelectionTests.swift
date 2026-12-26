import XCTest
@testable import StreamResolution

/// Verifies `preferDolby` chooses genuine Dolby Atmos / E-AC-3 / multichannel formats first and
/// falls back cleanly to standard stereo AAC when none are offered.
final class DolbySelectionTests: XCTestCase {
    private func decodeFormats(_ json: String) throws -> [PlayerResponse.Format] {
        try PlayerResponse.decode(Data(json.utf8)).audioFormats
    }

    func testPreferDolbySelectsEC3AndMultichannelOverStereoAAC() throws {
        let formats = try decodeFormats("""
        {
          "streamingData": {
            "adaptiveFormats": [
              {
                "itag": 140,
                "url": "https://rr1.googlevideo.com/stereo",
                "mimeType": "audio/mp4; codecs=\\"mp4a.40.2\\"",
                "averageBitrate": 129000
              },
              {
                "itag": 328,
                "url": "https://rr1.googlevideo.com/atmos",
                "mimeType": "audio/mp4; codecs=\\"ec-3\\"",
                "averageBitrate": 384000,
                "audioChannels": 6
              }
            ]
          }
        }
        """)
        let dolby = try XCTUnwrap(StreamSelection.playback(maxKbps: .max, preferDolby: true).pick(from: formats))
        XCTAssertEqual(dolby.itag, 328)
        XCTAssertTrue(dolby.isDolbyOrMultichannel)
    }

    func testPreferDolbyPicksMultichannelEvenIfLowerBitrateThanStereo() throws {
        let formats = try decodeFormats("""
        {
          "streamingData": {
            "adaptiveFormats": [
              {
                "itag": 141,
                "url": "https://rr1.googlevideo.com/stereo",
                "mimeType": "audio/mp4; codecs=\\"mp4a.40.2\\"",
                "averageBitrate": 400000
              },
              {
                "itag": 258,
                "url": "https://rr1.googlevideo.com/surround",
                "mimeType": "audio/mp4; codecs=\\"mp4a.40.2\\"",
                "averageBitrate": 386000,
                "audioChannels": 6
              }
            ]
          }
        }
        """)
        XCTAssertEqual(StreamSelection.playback(maxKbps: .max, preferDolby: true).pick(from: formats)?.itag, 258)
        XCTAssertEqual(StreamSelection.playback(maxKbps: .max, preferDolby: false).pick(from: formats)?.itag, 141)
    }

    func testPreferDolbyFallsBackToStereoWhenNoDolbyFormatExists() throws {
        let formats = try decodeFormats("""
        {
          "streamingData": {
            "adaptiveFormats": [
              {
                "itag": 139,
                "url": "https://rr1.googlevideo.com/low",
                "mimeType": "audio/mp4; codecs=\\"mp4a.40.5\\"",
                "averageBitrate": 48000
              },
              {
                "itag": 140,
                "url": "https://rr1.googlevideo.com/std",
                "mimeType": "audio/mp4; codecs=\\"mp4a.40.2\\"",
                "averageBitrate": 129000
              }
            ]
          }
        }
        """)
        XCTAssertEqual(StreamSelection.playback(maxKbps: .max, preferDolby: true).pick(from: formats)?.itag, 140)
    }

    func testPreferDolbySkipsOverBudgetMultichannelAndFallsBackToStereoWithinBudget() throws {
        let formats = try decodeFormats("""
        {
          "streamingData": {
            "adaptiveFormats": [
              {
                "itag": 139,
                "url": "https://rr1.googlevideo.com/stereo-low",
                "mimeType": "audio/mp4; codecs=\\"mp4a.40.5\\"",
                "averageBitrate": 48000
              },
              {
                "itag": 140,
                "url": "https://rr1.googlevideo.com/stereo",
                "mimeType": "audio/mp4; codecs=\\"mp4a.40.2\\"",
                "averageBitrate": 128000
              },
              {
                "itag": 328,
                "url": "https://rr1.googlevideo.com/atmos",
                "mimeType": "audio/mp4; codecs=\\"ec-3\\"",
                "averageBitrate": 384000,
                "audioChannels": 6
              }
            ]
          }
        }
        """)
        XCTAssertEqual(StreamSelection.playback(maxKbps: 128, preferDolby: true).pick(from: formats)?.itag, 140)
        XCTAssertEqual(StreamSelection.playback(maxKbps: 384, preferDolby: true).pick(from: formats)?.itag, 328)
        XCTAssertEqual(StreamSelection.playback(maxKbps: .max, preferDolby: false).pick(from: formats)?.itag, 140)
    }
}
