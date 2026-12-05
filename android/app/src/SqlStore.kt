package ir.dpb.gateway

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import ir.dpb.core.Event
import ir.dpb.core.Store
import ir.dpb.core.pendingResult
import org.json.JSONObject

class SqlStore(context: Context) : SQLiteOpenHelper(context, "dpb.db", null, 1), Store {
    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL("CREATE TABLE events(seq INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT NOT NULL, data TEXT NOT NULL, dedup TEXT UNIQUE)")
        db.execSQL("CREATE TABLE commands(id TEXT PRIMARY KEY, result TEXT NOT NULL)")
    }

    override fun onUpgrade(db: SQLiteDatabase, from: Int, to: Int) {}

    @Synchronized override fun addEvent(kind: String, data: JSONObject, dedupKey: String?): Event? {
        val values = ContentValues().apply {
            put("kind", kind); put("data", data.toString())
            if (dedupKey != null) put("dedup", dedupKey)
        }
        val seq = writableDatabase.insertWithOnConflict("events", null, values, SQLiteDatabase.CONFLICT_IGNORE)
        if (seq < 0) return null
        if (seq % 200 == 0L) writableDatabase.delete("events", "seq <= ?", arrayOf((seq - 5000).toString()))
        return Event(seq, kind, data)
    }

    private fun query(sql: String, vararg args: String): List<Event> {
        val out = ArrayList<Event>()
        readableDatabase.rawQuery(sql, args).use {
            while (it.moveToNext()) out.add(Event(it.getLong(0), it.getString(1), JSONObject(it.getString(2))))
        }
        return out
    }

    override fun eventsAfter(seq: Long, limit: Int) =
        query("SELECT seq,kind,data FROM events WHERE seq > ? ORDER BY seq LIMIT $limit", seq.toString())

    fun latest(kind: String, limit: Int) =
        query("SELECT seq,kind,data FROM events WHERE kind = ? ORDER BY seq DESC LIMIT $limit", kind)

    override fun lastSeq(): Long = readableDatabase.rawQuery("SELECT IFNULL((SELECT seq FROM sqlite_sequence WHERE name = 'events'),0)", null)
        .use { it.moveToFirst(); it.getLong(0) }

    @Synchronized override fun claimCommand(id: String): JSONObject? {
        readableDatabase.rawQuery("SELECT result FROM commands WHERE id = ?", arrayOf(id)).use {
            if (it.moveToFirst()) return JSONObject(it.getString(0))
        }
        writableDatabase.insertOrThrow("commands", null, ContentValues().apply {
            put("id", id); put("result", pendingResult().toString())
        })
        return null
    }

    @Synchronized override fun finishCommand(id: String, result: JSONObject) {
        writableDatabase.update("commands", ContentValues().apply { put("result", result.toString()) }, "id = ?", arrayOf(id))
    }

    /** Clears history but keeps sequence numbers and command ids. */
    fun clearHistory() { writableDatabase.delete("events", null, null) }
}
