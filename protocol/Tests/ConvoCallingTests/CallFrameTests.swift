import ConvoNet
import Testing

/// Who takes video, read from an answer: only a live video line counts.
@Test func anSDPSaysWhetherItTakesVideo() {
    func sdp(_ lines: String...) -> String { (["v=0", "m=application 9 UDP/DTLS/SCTP webrtc-datachannel", "a=mid:0"] + lines).joined(separator: "\r\n") + "\r\n" }
    let audio = "m=audio 9 UDP/TLS/RTP/SAVPF 111", video = "m=video 9 UDP/TLS/RTP/SAVPF 96"
    #expect(CallFrame.carriesVideo(sdp: sdp(audio, "a=sendrecv", video, "a=sendrecv")))
    #expect(CallFrame.carriesVideo(sdp: sdp(audio, "a=sendrecv", video, "a=recvonly")))      // no camera, but it watches
    #expect(CallFrame.carriesVideo(sdp: sdp(video, "a=sendrecv", audio, "a=inactive")))      // the audio line's direction isn't the video's
    #expect(!CallFrame.carriesVideo(sdp: sdp(audio, "a=sendrecv")))
    #expect(!CallFrame.carriesVideo(sdp: sdp(audio, "a=sendrecv", video, "a=inactive")))
    #expect(!CallFrame.carriesVideo(sdp: sdp(audio, "a=sendrecv", "m=video 0 UDP/TLS/RTP/SAVPF 96", "a=sendrecv")))
    #expect(!CallFrame.carriesVideo(sdp: ""))
}

@Test func callFramesRoundTrip() throws {
    for frame in [CallFrame.offer(sdp: "v=0\r\nm=audio", video: true), .offer(sdp: "x", video: false), .answer(sdp: "v=0"), .end] {
        #expect(try CallFrame.fromWire(frame.wire) == frame)
    }
    #expect(try CallFrame.fromWire([SyncFrame.request, 1, 2]) == nil)
    #expect(CallFrame.end.wire == [6])
    #expect(CallFrame.offer(sdp: "a", video: true).wire == [4, 1, 1, 0, 0, 0, 0x61])
}
