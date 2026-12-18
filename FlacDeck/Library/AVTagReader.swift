import AVFoundation
import Foundation

/// Tags for anything that isn't FLAC (MP3, M4A/ALAC/AAC, WAV, AIFF), read with AVFoundation.
nonisolated enum AVTagReader {
    static func read(url: URL, fileSize: Int64) async -> TrackTags? {
        var tags = TrackTags()
        do {
            let file = try AVAudioFile(forReading: url)
            let format = file.fileFormat
            tags.sampleRate = Int(format.sampleRate)
            tags.channels = Int(format.channelCount)
            tags.duration = format.sampleRate > 0 ? Double(file.length) / format.sampleRate : 0
            let description = format.streamDescription.pointee
            tags.codec = codecName(description.mFormatID, fileExtension: url.pathExtension)
            tags.bitDepth = bitDepth(of: description)
        } catch {
            return nil
        }
        if tags.duration > 0 {
            tags.bitrate = Int(Double(fileSize) * 8 / tags.duration / 1000)
        }

        let asset = AVURLAsset(url: url)
        guard let items = try? await asset.load(.metadata) else { return tags }
        for item in items {
            if let key = item.commonKey {
                switch key {
                case .commonKeyTitle:
                    tags.title = await text(item) ?? tags.title
                case .commonKeyArtist:
                    tags.artist = await text(item) ?? tags.artist
                case .commonKeyAlbumName:
                    tags.album = await text(item) ?? tags.album
                case .commonKeyCreationDate:
                    if tags.year == nil, let value = await text(item) {
                        tags.year = TrackTags.year(from: value)
                    }
                case .commonKeyArtwork:
                    tags.hasArtwork = true
                default:
                    break
                }
            }
            guard let identifier = item.identifier else { continue }
            switch identifier {
            case .id3MetadataBand, .iTunesMetadataAlbumArtist:
                tags.albumArtist = await text(item) ?? tags.albumArtist
            case .id3MetadataContentType, .iTunesMetadataUserGenre:
                tags.genre = await text(item) ?? tags.genre
            case .id3MetadataTrackNumber:
                let value = await text(item) ?? ""
                let pair = TrackTags.numberPair(value)
                tags.trackNumber = pair.number
                tags.trackTotal = pair.total
            case .id3MetadataPartOfASet:
                let value = await text(item) ?? ""
                let pair = TrackTags.numberPair(value)
                tags.discNumber = pair.number
                tags.discTotal = pair.total
            case .iTunesMetadataTrackNumber:
                if let pair = await iTunesPair(item) {
                    tags.trackNumber = pair.number
                    tags.trackTotal = pair.total
                }
            case .iTunesMetadataDiscNumber:
                if let pair = await iTunesPair(item) {
                    tags.discNumber = pair.number
                    tags.discTotal = pair.total
                }
            case .id3MetadataUnsynchronizedLyric, .iTunesMetadataLyrics:
                if let lyrics = await text(item), !lyrics.isEmpty {
                    tags.hasLyrics = true
                }
            default:
                break
            }
        }
        return tags
    }

    static func artwork(url: URL) async -> Data? {
        let asset = AVURLAsset(url: url)
        guard let items = try? await asset.load(.metadata) else { return nil }
        for item in items where item.commonKey == .commonKeyArtwork {
            if let data = (try? await item.load(.dataValue)) ?? nil {
                return data
            }
        }
        return nil
    }

    /// Lyrics saved in an MP3 or M4A file's tags.
    static func lyrics(url: URL) async -> String? {
        let asset = AVURLAsset(url: url)
        guard let items = try? await asset.load(.metadata) else { return nil }
        for item in items {
            guard let identifier = item.identifier,
                  identifier == .id3MetadataUnsynchronizedLyric || identifier == .iTunesMetadataLyrics else { continue }
            if let text = await text(item) {
                return text
            }
        }
        return nil
    }

    private static func text(_ item: AVMetadataItem) async -> String? {
        guard let value = (try? await item.load(.stringValue)) ?? nil else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// "3 of 12" for a track or disc number in an M4A file, for Get Info.
    static func numberPair(of item: AVMetadataItem) async -> String? {
        guard let pair = await iTunesPair(item), let number = pair.number else { return nil }
        return pair.total.map { "\(number) of \($0)" } ?? "\(number)"
    }

    /// iTunes stores track and disc numbers as 8 bytes: 0, 0, number (2 bytes), total (2 bytes), 0, 0.
    private static func iTunesPair(_ item: AVMetadataItem) async -> (number: Int?, total: Int?)? {
        guard let data = (try? await item.load(.dataValue)) ?? nil, data.count >= 6 else {
            if let number = (try? await item.load(.numberValue)) ?? nil {
                return (number.intValue, nil)
            }
            return nil
        }
        let bytes = [UInt8](data)
        let number = Int(bytes[2]) << 8 | Int(bytes[3])
        let total = Int(bytes[4]) << 8 | Int(bytes[5])
        return (number > 0 ? number : nil, total > 0 ? total : nil)
    }

    private static func codecName(_ formatID: AudioFormatID, fileExtension: String) -> String {
        switch formatID {
        case kAudioFormatFLAC: return "FLAC"
        case kAudioFormatAppleLossless: return "ALAC"
        case kAudioFormatMPEGLayer3: return "MP3"
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2: return "AAC"
        case kAudioFormatOpus: return "Opus"
        case kAudioFormatLinearPCM:
            switch fileExtension.lowercased() {
            case "wav": return "WAV"
            case "aif", "aiff", "aifc": return "AIFF"
            default: return "PCM"
            }
        default:
            return fileExtension.uppercased()
        }
    }

    private static func bitDepth(of description: AudioStreamBasicDescription) -> Int {
        switch description.mFormatID {
        case kAudioFormatLinearPCM:
            return Int(description.mBitsPerChannel)
        case kAudioFormatAppleLossless, kAudioFormatFLAC:
            // The source bit depth is kept in the format flags: 1 = 16, 2 = 20, 3 = 24, 4 = 32 bit.
            switch description.mFormatFlags {
            case 1: return 16
            case 2: return 20
            case 3: return 24
            case 4: return 32
            default: return 0
            }
        default:
            return 0
        }
    }
}
