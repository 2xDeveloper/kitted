/// Where the app finds its server. Set both values before you build. See server/ for the Worker they belong to.
enum ServerConfig {
    /// The address of your own Worker.
    static let baseURL = "https://your-worker.example.com"

    /// Signs the random device ID the app sends, so nobody can invent new devices to get more free renders.
    /// The Worker holds the same value as KITTED_APP_SECRET (server/deploy.sh copies it there). It ships in the
    /// app, so it stops casual abuse, not someone who cracks the app. The spend caps on the server cover the rest.
    static let appSecret = "replace-with-a-long-random-string"
}
