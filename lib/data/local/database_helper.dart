import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';

class DatabaseHelper {
  static final DatabaseHelper _instance = DatabaseHelper._internal();
  factory DatabaseHelper() => _instance;
  DatabaseHelper._internal();

  static Database? _db;

  Future<Database> get database async {
    _db ??= await _initDB();
    return _db!;
  }

  Future<Database> _initDB() async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, 'cai_app.db');
    return openDatabase(
      path,
      version: 2,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE users (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        email TEXT NOT NULL UNIQUE,
        passwordHash TEXT NOT NULL,
        createdAt TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE vehicles (
        id TEXT PRIMARY KEY,
        userId TEXT NOT NULL DEFAULT 'local_user',
        make TEXT NOT NULL,
        model TEXT NOT NULL,
        year INTEGER NOT NULL,
        vin TEXT NOT NULL,
        fuelLevel REAL NOT NULL DEFAULT 0.0,
        mileage REAL NOT NULL DEFAULT 0.0,
        scheduledServices TEXT NOT NULL DEFAULT '[]'
      )
    ''');

    await db.execute('''
      CREATE TABLE maintenance_records (
        id TEXT PRIMARY KEY,
        vehicleId TEXT NOT NULL,
        serviceType TEXT NOT NULL,
        date TEXT NOT NULL,
        mileage REAL NOT NULL,
        notes TEXT NOT NULL DEFAULT '',
        FOREIGN KEY (vehicleId) REFERENCES vehicles(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE scan_snapshots (
        id TEXT PRIMARY KEY,
        vehicleId TEXT NOT NULL,
        timestamp TEXT NOT NULL,
        diagnosticCodes TEXT NOT NULL DEFAULT '[]',
        liveData TEXT NOT NULL DEFAULT '{}',
        freezeFrames TEXT NOT NULL DEFAULT '{}',
        notes TEXT,
        isCleared INTEGER NOT NULL DEFAULT 0,
        FOREIGN KEY (vehicleId) REFERENCES vehicles(id) ON DELETE CASCADE
      )
    ''');
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      // Add users table
      await db.execute('''
        CREATE TABLE IF NOT EXISTS users (
          id TEXT PRIMARY KEY,
          name TEXT NOT NULL,
          email TEXT NOT NULL UNIQUE,
          passwordHash TEXT NOT NULL,
          createdAt TEXT NOT NULL
        )
      ''');
      // Add userId column to existing vehicles
      await db.execute(
          "ALTER TABLE vehicles ADD COLUMN userId TEXT NOT NULL DEFAULT 'local_user'");
    }
  }

  Future<void> init() async {
    await database;
  }

  Future<void> close() async {
    final db = _db;
    if (db != null) {
      await db.close();
      _db = null;
    }
  }
}
