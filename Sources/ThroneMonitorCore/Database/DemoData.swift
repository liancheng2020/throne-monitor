import Foundation

/// Synthetic only. No paths, installed apps, interface counters or user defaults.
enum DemoData {
    static let path = ":memory:"

    static func speedHistory(at now: Date) -> [SpeedSample] {
        (0..<60).map { index in
            let t = Double(index)
            let wave = sin(t * 0.24) + 0.4 * cos(t * 0.65)
            return SpeedSample(
                timestamp: now.addingTimeInterval(t - 59),
                uploadBytesPerSec: (1.2 + 0.65 * cos(t * 0.42)) * 1e6,
                downloadBytesPerSec: (5.4 + 2.6 * wave + sin(t * 1.8)) * 1e6,
                activeInterfaces: []
            )
        }
    }

    // Use the production aggregation queries on disjoint hourly and minute samples.
    static func seedSQL(at now: Date) -> String {
        let end = Int64(now.timeIntervalSince1970) / 60 * 60
        let start = (end / 3600 - 24) * 3600
        return """
        CREATE TABLE config_meta(profile_id INTEGER PRIMARY KEY, name TEXT, group_name TEXT, type TEXT);
        INSERT INTO config_meta VALUES (1,'东京 01','Demo','VMess'),(2,'新加坡 02','Demo','VLESS'),
            (3,'法兰克福 03','Demo','Trojan'),(4,'西雅图 04','Demo','Shadowsocks'),(-101,'Direct','','direct');
        CREATE TABLE app_meta(process_name TEXT, last_path TEXT);
        CREATE TABLE config_traffic_hour AS
            WITH RECURSIVE hours(n) AS (VALUES(1) UNION ALL SELECT n+1 FROM hours WHERE n < 24*60)
            SELECT \(start) - n*3600 AS bucket_start, 1+(n%4) AS profile_id,
                (8+(n*17)%30)*1000000 AS up, (35+(n*47)%190)*(5-n%4)*500000 AS down
            FROM hours;
        CREATE TABLE config_traffic_minute AS
            WITH RECURSIVE minutes(n) AS (VALUES(0) UNION ALL SELECT n+1 FROM minutes WHERE \(end)-60*n > \(start))
            SELECT \(end)-n*60 AS bucket_start, 1+((n/53)%4) AS profile_id,
                180000 + 9000*abs(n%63-31) + 42000*max(0,20-abs(n%211-68)) AS up,
                420000 + 30000*abs(n%115-57) + 24000*abs(n%31-15)
                  + 96000*max(0,53-abs(n%372-143)) + 60000*max(0,28-abs(n%251-21)) AS down
            FROM minutes;
        INSERT INTO config_traffic_minute VALUES (\(end),-101,125000,520000);
        \(appTable("hour"))
        \(appTable("minute"))
        """
    }

    private static func appTable(_ granularity: String) -> String {
        let step = granularity == "hour" ? 3600 : 60
        return """
        CREATE TABLE app_traffic_\(granularity) AS
            SELECT bucket_start, CASE (bucket_start / \(step)) % 12
                WHEN 0 THEN 'Demo Music' WHEN 1 THEN 'Demo Mail'
                WHEN 2 THEN 'Demo Studio' WHEN 3 THEN 'Demo Studio'
                WHEN 4 THEN 'Demo Drive' WHEN 5 THEN 'Demo Drive' WHEN 6 THEN 'Demo Drive'
                ELSE 'Demo Browser' END AS process_name, up, down
            FROM config_traffic_\(granularity);
        """
    }
}
