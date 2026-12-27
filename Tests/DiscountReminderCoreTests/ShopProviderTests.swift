@testable import DiscountReminderCore
import Foundation
import XCTest

private final class TradeInnRedirectStubProtocol: URLProtocol, @unchecked Sendable {
    static let lock = NSLock()
    static var requestedURLs: [String] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        Self.lock.lock()
        Self.requestedURLs.append(url.absoluteString)
        Self.lock.unlock()

        if url.host == "tradeinn.com" {
            let redirect = HTTPURLResponse(
                url: url,
                statusCode: 301,
                httpVersion: nil,
                headerFields: ["Location": "http://www.tradeinn.com/snowinn/en/elan/140000001/p"]
            )!
            client?.urlProtocol(self, didReceive: redirect, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data())
            client?.urlProtocolDidFinishLoading(self)
        } else {
            let ok = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/html; charset=utf-8"]
            )!
            let html = """
            <html>
              <head><title>Elan Playmaker 101</title></head>
              <body><input type="hidden" id="precio_producto_euros" value="349.00" /></body>
            </html>
            """.data(using: .utf8)!
            client?.urlProtocol(self, didReceive: ok, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: html)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}

final class ShopProviderTests: XCTestCase {
    func testAmazonAsinExtractionAndCanonicalURL() {
        let provider = AmazonShopProvider()
        let url = URL(string: "https://www.amazon.de/Sony-WH-1000XM5/dp/B09XS7JWHH/ref=sr_1_3?keywords=sony")!
        XCTAssertTrue(provider.canHandle(url: url))
        XCTAssertEqual(provider.getStoreId(for: url), "amazon.de")
        XCTAssertEqual(provider.extractExternalId(from: url), "B09XS7JWHH")
        XCTAssertEqual(
            provider.buildCanonicalURL(resolvedURL: url, externalId: "b09xs7jwhh"),
            "https://www.amazon.de/dp/B09XS7JWHH"
        )

        let ukURL = URL(string: "https://www.amazon.co.uk/gp/product/B0BSHF7WHW")!
        XCTAssertEqual(provider.getStoreId(for: ukURL), "amazon.co.uk")
        XCTAssertEqual(provider.extractExternalId(from: ukURL), "B0BSHF7WHW")
    }

    func testAmazonParseHTMLSuccessAndDiscount() {
        let provider = AmazonShopProvider()
        let html = """
        <html>
          <head><title>Sony Headphones</title></head>
          <body>
            <span id="productTitle">  Sony WH-1000XM5 Wireless Headphones  </span>
            <img id="landingImage" data-old-hires="https://images.example.com/sony.jpg" />
            <div class="priceToPay"><span class="a-offscreen">279,00 €</span></div>
            <div class="basisPrice"><span class="a-offscreen">349,00 €</span></div>
            <script>var data = {"gtin13":"4548736132580"};</script>
          </body>
        </html>
        """
        let result = provider.parseHTML(html, pageURL: URL(string: "https://www.amazon.de/dp/B09XS7JWHH")!)
        XCTAssertTrue(result.isSuccess)
        XCTAssertEqual(result.title, "Sony WH-1000XM5 Wireless Headphones")
        XCTAssertEqual(result.currentPriceCents, 27900)
        XCTAssertEqual(result.originalPriceCents, 34900)
        XCTAssertEqual(result.discountPercent, 20)
        XCTAssertEqual(result.currency, "EUR")
        XCTAssertEqual(result.ean, "4548736132580")
        XCTAssertTrue(result.isInStock)
    }

    func testAmazonAntiBotDetection() {
        let provider = AmazonShopProvider()
        let html = "<html><head><title>Robot Check</title></head><body><form action='/errors/validateCaptcha'></form></body></html>"
        let result = provider.parseHTML(html, pageURL: URL(string: "https://www.amazon.de/dp/B09XS7JWHH")!)
        XCTAssertFalse(result.isSuccess)
        XCTAssertEqual(result.errorKind, .rateLimitedOrBlocked)
    }

    func testUniversalJsonLdParsing() {
        let provider = UniversalShopProvider()
        let html = """
        <html>
          <head>
            <script type="application/ld+json">
            {
              "@context": "https://schema.org",
              "@graph": [
                {
                  "@type": "Product",
                  "name": "Keychron Q1 Pro",
                  "image": ["https://cdn.example.com/q1.png"],
                  "gtin13": "4895248832145",
                  "offers": {
                    "@type": "Offer",
                    "price": "199.99",
                    "priceCurrency": "USD",
                    "availability": "https://schema.org/InStock"
                  }
                }
              ]
            }
            </script>
          </head>
          <body></body>
        </html>
        """
        let result = provider.parseHTML(html, pageURL: URL(string: "https://www.keychron.com/products/keychron-q1-pro")!)
        XCTAssertTrue(result.isSuccess)
        XCTAssertEqual(result.title, "Keychron Q1 Pro")
        XCTAssertEqual(result.currentPriceCents, 19999)
        XCTAssertEqual(result.currency, "USD")
        XCTAssertEqual(result.imageUrl, "https://cdn.example.com/q1.png")
        XCTAssertEqual(result.ean, "4895248832145")
        XCTAssertTrue(result.isInStock)
    }

    func testUniversalOpenGraphFallback() {
        let provider = UniversalShopProvider()
        let html = """
        <html>
          <head>
            <meta property="og:title" content="Patagonia Jacket" />
            <meta property="og:image" content="//cdn.shop.example/jacket.jpg" />
            <meta property="product:price:amount" content="149.50" />
            <meta property="product:price:currency" content="EUR" />
          </head>
          <body></body>
        </html>
        """
        let result = provider.parseHTML(html, pageURL: URL(string: "https://shop.example/jacket")!)
        XCTAssertTrue(result.isSuccess)
        XCTAssertEqual(result.title, "Patagonia Jacket")
        XCTAssertEqual(result.currentPriceCents, 14950)
        XCTAssertEqual(result.currency, "EUR")
        XCTAssertEqual(result.imageUrl, "https://cdn.shop.example/jacket.jpg")
    }

    func testUniversalTradeInnHiddenInputPriceParsing() {
        let provider = UniversalShopProvider()
        let pageURL = URL(string: "https://www.tradeinn.com/snowinn/en/elan-playmaker-101/140000001/p")!

        let htmlIdFirst = """
        <html>
          <head><title>Elan Playmaker 101 Skis</title></head>
          <body>
            <input type="hidden" id="precio_producto_euros" value="319.99" />
          </body>
        </html>
        """
        let r1 = provider.parseHTML(htmlIdFirst, pageURL: pageURL)
        XCTAssertTrue(r1.isSuccess)
        XCTAssertEqual(r1.currentPriceCents, 31999)
        XCTAssertEqual(r1.currency, "EUR")

        let htmlValueFirst = """
        <html>
          <head><title>Elan Playmaker 101 Skis</title></head>
          <body>
            <input type="hidden" value="279,50" id="precio_producto_euros" />
          </body>
        </html>
        """
        let r2 = provider.parseHTML(htmlValueFirst, pageURL: pageURL)
        XCTAssertTrue(r2.isSuccess)
        XCTAssertEqual(r2.currentPriceCents, 27950)
        XCTAssertEqual(r2.currency, "EUR")
    }

    func testUniversalFetchUpgradesHttpsToHttpRedirectAndSucceeds() async {
        TradeInnRedirectStubProtocol.lock.lock()
        TradeInnRedirectStubProtocol.requestedURLs = []
        TradeInnRedirectStubProtocol.lock.unlock()

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [TradeInnRedirectStubProtocol.self]
        let session = URLSession(configuration: config)
        let provider = UniversalShopProvider(session: session)

        let result = await provider.fetchProduct(url: URL(string: "https://tradeinn.com/snowinn/en/elan/140000001/p")!)
        XCTAssertTrue(result.isSuccess)
        XCTAssertEqual(result.currentPriceCents, 34900)
        XCTAssertEqual(result.currency, "EUR")

        TradeInnRedirectStubProtocol.lock.lock()
        let seen = TradeInnRedirectStubProtocol.requestedURLs
        TradeInnRedirectStubProtocol.lock.unlock()
        XCTAssertEqual(seen, [
            "https://tradeinn.com/snowinn/en/elan/140000001/p",
            "https://www.tradeinn.com/snowinn/en/elan/140000001/p"
        ])
    }
}
