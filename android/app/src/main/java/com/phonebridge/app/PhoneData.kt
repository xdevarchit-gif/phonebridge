package com.phonebridge.app

import android.content.Context
import android.provider.CallLog
import android.provider.ContactsContract.CommonDataKinds.Phone
import android.provider.Telephony
import org.json.JSONArray
import org.json.JSONObject

/** Reads contacts, SMS and call history from the phone. Every query returns empty if the permission is missing. */
object PhoneData {
    @Volatile private var names: Map<String, String> = emptyMap()

    fun key(number: String?): String {
        val d = (number ?: "").filter { it.isDigit() }
        return if (d.length > 10) d.takeLast(10) else d
    }

    fun nameFor(number: String?): String {
        val k = key(number)
        return if (k.isEmpty()) "" else names[k] ?: ""
    }

    fun contacts(ctx: Context): JSONArray {
        val arr = JSONArray()
        val map = HashMap<String, String>()
        try {
            ctx.contentResolver.query(
                Phone.CONTENT_URI, arrayOf(Phone.DISPLAY_NAME, Phone.NUMBER),
                null, null, Phone.DISPLAY_NAME + " ASC"
            )?.use { c ->
                val seen = HashSet<String>()
                while (c.moveToNext() && arr.length() < 5000) {
                    val name = c.getString(0) ?: continue
                    val num = c.getString(1) ?: continue
                    val k = key(num)
                    if (k.isEmpty() || !seen.add("$name|$k")) continue
                    map.putIfAbsent(k, name)
                    arr.put(JSONObject().put("name", name).put("number", num))
                }
            }
        } catch (_: Exception) {
        }
        if (map.isNotEmpty()) names = map
        return arr
    }

    fun sms(ctx: Context, limit: Int = 500): JSONArray {
        val arr = JSONArray()
        try {
            ctx.contentResolver.query(
                Telephony.Sms.CONTENT_URI,
                arrayOf(
                    Telephony.Sms._ID, Telephony.Sms.ADDRESS, Telephony.Sms.BODY, Telephony.Sms.DATE,
                    Telephony.Sms.TYPE, Telephony.Sms.THREAD_ID, Telephony.Sms.READ
                ),
                null, null, Telephony.Sms.DATE + " DESC"
            )?.use { c ->
                while (c.moveToNext() && arr.length() < limit) {
                    val address = c.getString(1) ?: ""
                    arr.put(
                        JSONObject()
                            .put("id", c.getLong(0))
                            .put("address", address)
                            .put("name", nameFor(address))
                            .put("body", c.getString(2) ?: "")
                            .put("date", c.getLong(3))
                            .put("type", c.getInt(4))
                            .put("thread", c.getLong(5))
                            .put("read", c.getInt(6) == 1)
                    )
                }
            }
        } catch (_: Exception) {
        }
        return arr
    }

    fun callLog(ctx: Context, limit: Int = 150): JSONArray {
        val arr = JSONArray()
        try {
            ctx.contentResolver.query(
                CallLog.Calls.CONTENT_URI,
                arrayOf(
                    CallLog.Calls._ID, CallLog.Calls.NUMBER, CallLog.Calls.CACHED_NAME,
                    CallLog.Calls.TYPE, CallLog.Calls.DATE, CallLog.Calls.DURATION
                ),
                null, null, CallLog.Calls.DATE + " DESC"
            )?.use { c ->
                while (c.moveToNext() && arr.length() < limit) {
                    val number = c.getString(1) ?: ""
                    val cached = c.getString(2) ?: ""
                    arr.put(
                        JSONObject()
                            .put("id", c.getLong(0))
                            .put("number", number)
                            .put("name", cached.ifBlank { nameFor(number) })
                            .put("type", c.getInt(3))
                            .put("date", c.getLong(4))
                            .put("duration", c.getLong(5))
                    )
                }
            }
        } catch (_: Exception) {
        }
        return arr
    }
}
