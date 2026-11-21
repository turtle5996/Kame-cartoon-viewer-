package dev.kame.kame_app

import com.hierynomus.msdtyp.AccessMask
import com.hierynomus.msfscc.fileinformation.FileIdBothDirectoryInformation
import com.hierynomus.mssmb2.SMB2CreateDisposition
import com.hierynomus.mssmb2.SMB2ShareAccess
import com.hierynomus.security.bc.BCSecurityProvider
import com.hierynomus.smbj.SMBClient
import com.hierynomus.smbj.SmbConfig
import com.hierynomus.smbj.auth.AuthenticationContext
import com.hierynomus.smbj.session.Session
import com.hierynomus.smbj.share.DiskShare
import com.rapid7.client.dcerpc.mssrvs.ServerService
import com.rapid7.client.dcerpc.transport.SMBTransportFactories
import java.io.File
import java.util.EnumSet
import java.util.concurrent.TimeUnit

internal object LocalSmb {
    private val extensions = setOf("cbz", "zip", "epub", "pdf", "txt", "jpg", "jpeg", "png", "webp", "gif", "bmp")
    private fun args(input: Map<String, Any?>): Map<String, Any?> {
        val host = input["host"] as? String ?: throw IllegalArgumentException("서버 주소 없음")
        val port = (input["port"] as? Number)?.toInt() ?: throw IllegalArgumentException("포트 없음")
        val user = input["username"] as? String ?: throw IllegalArgumentException("아이디 없음")
        val password = input["password"] as? String ?: throw IllegalArgumentException("비밀번호 없음")
        if (host.isEmpty() || port !in 1..65535 || listOf(host,user,password).any { it.any { c -> c.code < 32 || c.code == 127 } }) throw IllegalArgumentException("올바른 연결 정보를 입력하세요")
        return input
    }
    private fun <T> session(input: Map<String, Any?>, action: (Session) -> T): T {
        args(input)
        val config = SmbConfig.builder().withSecurityProvider(BCSecurityProvider()).withTimeout(30, TimeUnit.SECONDS)
            .withSoTimeout(45, TimeUnit.SECONDS).withBufferSize(65536).withMultiProtocolNegotiate(true).build()
        SMBClient(config).use { client ->
            client.connect(input["host"] as String, (input["port"] as Number).toInt()).use { connection ->
                val user = input["username"] as String
                val password = input["password"] as String
                val context = if (user.isEmpty() && password.isEmpty()) AuthenticationContext.anonymous() else {
                    val split = user.indexOf('\\')
                    AuthenticationContext(if (split < 0) user else user.substring(split + 1), password.toCharArray(), if (split < 0) "" else user.substring(0, split))
                }
                val authenticated = try { connection.authenticate(context) } catch (e: Exception) {
                    if (user.isEmpty() && password.isEmpty()) connection.authenticate(AuthenticationContext.guest()) else throw e
                }
                authenticated.use { return action(it) }
            }
        }
    }
    fun shares(input: Map<String, Any?>): List<String> = session(input) { session ->
        run {
            val transport = SMBTransportFactories.SRVSVC.getTransport(session)
            val service = ServerService(transport)
            try { service.getShares1().filter { it.type and 0xffff == 0 && !it.netName.endsWith("$") }.map { it.netName } }
            catch (_: Exception) { service.getShares0().map { it.netName }.filter { !it.endsWith("$") } }
        }
    }
    fun connect(input: Map<String, Any?>, filesDir: File): Map<String, String> {
        args(input)
        val shareName = input["share"] as? String ?: throw IllegalArgumentException("공유폴더 없음")
        val subpath = input["subpath"] as? String ?: ""
        val id = input["id"] as? String ?: throw IllegalArgumentException("저장소 ID 없음")
        val name = input["name"] as? String ?: throw IllegalArgumentException("저장소 이름 없음")
        if (!id.matches(Regex("smb_[0-9a-f]{64}")) || shareName.isEmpty() || shareName.any { it == '/' || it == '\\' || it == '"' || it == ';' || it.code < 32 } || subpath.startsWith('/') || subpath.split('/').any { it == "." || it == ".." } || subpath.any { it == '\\' || it == '"' || it == ';' || it.code < 32 } || name.trim().isEmpty() || name.trim().length > 80) throw IllegalArgumentException("올바른 저장소 정보를 입력하세요")
        val root = File(filesDir, "libraries").apply { mkdirs() }
        val dest = File(root, id)
        val staging = File(root, "$id.staging")
        val old = File(root, "$id.old")
        staging.deleteRecursively()
        try {
            if (!staging.mkdirs()) throw IllegalStateException("임시 폴더 생성 실패")
            session(input) { session ->
                (session.connectShare(shareName) as DiskShare).use { share ->
                    val remote = subpath.trim('/').replace('/', '\\')
                    if (remote.isNotEmpty() && !share.folderExists(remote)) throw IllegalArgumentException("하위 폴더가 없습니다")
                    fun copy(path: String, local: File) {
                        for (entry: FileIdBothDirectoryInformation in share.list(path)) {
                            val child = entry.fileName
                            if (child == "." || child == ".." || child.startsWith('.') || child.equals("@eaDir", true) || child.equals("#recycle", true) || child.any { it == '/' || it == '\\' || it.code < 32 || it.code == 127 } || entry.fileAttributes and 0x400L != 0L) continue
                            val target = File(local, child)
                            if (!target.canonicalPath.startsWith(staging.canonicalPath + File.separator)) throw IllegalStateException("잘못된 파일 경로")
                            val remoteChild = if (path.isEmpty()) child else "$path\\$child"
                            if (entry.fileAttributes and 0x10L != 0L) { if (!target.mkdirs()) throw IllegalStateException("폴더 생성 실패"); copy(remoteChild, target) }
                            else if (child.substringAfterLast('.', "").lowercase() in extensions) {
                                share.openFile(remoteChild, EnumSet.of(AccessMask.GENERIC_READ), null, EnumSet.of(SMB2ShareAccess.FILE_SHARE_READ), SMB2CreateDisposition.FILE_OPEN, null).use { file ->
                                    file.inputStream.use { source -> target.outputStream().use { source.copyTo(it) } }
                                }
                            }
                        }
                    }
                    copy(remote, staging)
                }
            }
            old.deleteRecursively()
            if (dest.exists() && !dest.renameTo(old)) throw IllegalStateException("기존 사본 보존 실패")
            if (!staging.renameTo(dest)) { old.renameTo(dest); throw IllegalStateException("사본 저장 실패") }
            old.deleteRecursively()
            return mapOf("path" to dest.path)
        } finally { staging.deleteRecursively() }
    }
}
