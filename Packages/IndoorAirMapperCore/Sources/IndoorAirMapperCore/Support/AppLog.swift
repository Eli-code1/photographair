import OSLog

/// Loggers by category (spec §90). Never log photo data or the text of user notes.
public enum AppLog {
    private static let subsystem = "edu.wisc.pathology.IndoorAirMapper"

    public static let app = Logger(subsystem: subsystem, category: "app")
    public static let scan = Logger(subsystem: subsystem, category: "scan")
    public static let ar = Logger(subsystem: subsystem, category: "ar")
    public static let hvac = Logger(subsystem: subsystem, category: "hvac")
    public static let persistence = Logger(subsystem: subsystem, category: "persistence")
    public static let export = Logger(subsystem: subsystem, category: "export")
    public static let airflow = Logger(subsystem: subsystem, category: "airflow")
}
