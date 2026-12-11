import Foundation
@testable import KimeNodes
import KimeUITestSupport
import Testing

// Group: I (images).
// Upstream: Tests/ASBasicImageDownloaderContextTests.mm.
//
// Upstream's process-wide `+[ASBasicImageDownloaderContext contextForURL:]` table is per downloader
// in Kime (`URLSessionImageLoader.context(for:)`). The OCMock `NSURLSessionTask` becomes a recording
// `DownloadTaskCancelling` fake.

/// Upstream `-randomURL`: a random URL for each test (not really a URL).
private func randomURL() -> URL {
    URL(string: UUID().uuidString)!
}

/// Stands in for upstream's `[OCMockObject mockForClass:[NSURLSessionTask class]]`.
private final class ImageRecordingSessionTask: DownloadTaskCancelling {
    let cancelCount = Counter()

    func cancel() {
        cancelCount.increment()
    }
}

@Suite struct BasicImageDownloaderContextTests {
    // upstream: ASBasicImageDownloaderContextTests.testContextCreation
    @Test func contextCreation() {
        let downloader = URLSessionImageLoader()
        let url = randomURL()
        let c1 = downloader.context(for: url)
        let c2 = downloader.context(for: url)
        #expect(c1 === c2, "Context objects are not the same")
    }

    // upstream: ASBasicImageDownloaderContextTests.testContextInvalidation
    @Test func contextInvalidation() {
        let downloader = URLSessionImageLoader()
        let url = randomURL()
        let context = downloader.context(for: url)
        context.cancel()
        #expect(context.isCancelled, "Context should be cancelled")
    }

    // upstream: ASBasicImageDownloaderContextTests.testAsyncContextInvalidation
    @Test(.disabled("upstream disabled (commented out): unreliable, facebook/AsyncDisplayKit#459"))
    func asyncContextInvalidation() async {
        let downloader = URLSessionImageLoader()
        let url = randomURL()
        let context = downloader.context(for: url)

        let observer = Task.detached {
            #expect(context.isCancelled, "Context should be cancelled")
        }

        context.cancel()
        await observer.value
    }

    // upstream: ASBasicImageDownloaderContextTests.testContextSessionCanceled
    @Test func contextSessionCanceled() {
        let downloader = URLSessionImageLoader()
        let url = randomURL()
        let task = ImageRecordingSessionTask()
        let context = downloader.context(for: url)
        context.sessionTask = task

        context.cancel()

        #expect(task.cancelCount.count == 1)
        withExtendedLifetime(task) {}
    }
}
