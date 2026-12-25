// Rétrova — conversion d'une image de disque (.cue/.bin, .gdi, .iso, .toc, .nrg, .cdi) en .chd,
// avec le moteur CHD de MAME (même résultat que « chdman createcd »).
// Les .cdi (DiscJuggler, format des Dreamcast « selfboot ») que chdman ne sait pas lire sont décodés
// ici, d'après la description du format utilisée par Flycast (cdipsr, issu de cdirip).
#include "retrova_chd.h"

#include "cdrom.h"
#include "chd.h"
#include "corefile.h"
#include "ioprocs.h"
#include "osdcore.h"
#include "osdfile.h"
#include "hashing.h"

#include <cctype>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <memory>
#include <string>
#include <vector>
#include <algorithm>

namespace {

class cd_compressor : public chd_file_compressor
{
public:
	cd_compressor(cdrom_file::toc &toc, cdrom_file::track_input_info &info) : m_toc(toc), m_info(info) { }
	bool failed = false;

	uint32_t read_data(void *_dest, uint64_t offset, uint32_t length) override
	{
		uint8_t *dest = reinterpret_cast<uint8_t *>(_dest);
		memset(dest, 0, length);
		uint64_t startoffs = 0;
		uint32_t length_remaining = length;
		for (int tracknum = 0; tracknum < m_toc.numtrks; tracknum++)
		{
			const cdrom_file::track_info &trackinfo = m_toc.tracks[tracknum];
			uint64_t endoffs = startoffs + (uint64_t)(trackinfo.frames + trackinfo.extraframes) * cdrom_file::FRAME_SIZE;
			if (offset >= startoffs && offset < endoffs)
			{
				if (!m_file || m_lastfile.compare(m_info.track[tracknum].fname) != 0)
				{
					m_file.reset();
					m_lastfile = m_info.track[tracknum].fname;
					if (util::core_file::open(m_lastfile, OPEN_FLAG_READ, m_file)) { failed = true; return 0; }
				}
				uint64_t bytesperframe = trackinfo.datasize + trackinfo.subsize;
				uint64_t src_track_start = m_info.track[tracknum].offset;
				uint64_t src_track_end = src_track_start + bytesperframe * (uint64_t)trackinfo.frames;
				uint64_t split_track_start = src_track_end - ((uint64_t)trackinfo.splitframes * bytesperframe);
				uint64_t pad_track_start = split_track_start - ((uint64_t)trackinfo.padframes * bytesperframe);
				if ((uint64_t)trackinfo.splitframes == 0L)
					split_track_start = UINT64_MAX;

				while (length_remaining != 0 && offset < endoffs)
				{
					uint64_t src_frame_start = src_track_start + ((offset - startoffs) / cdrom_file::FRAME_SIZE) * bytesperframe;
					if (src_frame_start >= split_track_start && src_frame_start < src_track_end && m_lastfile.compare(m_info.track[tracknum + 1].fname) != 0)
					{
						m_file.reset();
						m_lastfile = m_info.track[tracknum + 1].fname;
						if (util::core_file::open(m_lastfile, OPEN_FLAG_READ, m_file)) { failed = true; return 0; }
					}
					if (src_frame_start < src_track_end)
					{
						if (src_frame_start >= pad_track_start && src_frame_start < split_track_start)
						{
							memset(dest, 0, bytesperframe);
						}
						else
						{
							std::error_condition err = m_file->seek(
									(src_frame_start >= split_track_start) ? src_frame_start - split_track_start : src_frame_start, SEEK_SET);
							std::size_t count = 0;
							if (!err)
								std::tie(err, count) = read(*m_file, dest, bytesperframe);
							if (err || (count != bytesperframe)) { failed = true; return 0; }
						}
						if (m_info.track[tracknum].swap)
							for (uint32_t i = 0; i < 2352; i += 2)
								std::swap(dest[i], dest[i + 1]);
					}
					offset += cdrom_file::FRAME_SIZE;
					dest += cdrom_file::FRAME_SIZE;
					length_remaining -= cdrom_file::FRAME_SIZE;
					if (length_remaining == 0)
						break;
				}
			}
			startoffs = endoffs;
		}
		return length - length_remaining;
	}

private:
	std::string m_lastfile;
	util::core_file::ptr m_file;
	cdrom_file::toc &m_toc;
	cdrom_file::track_input_info &m_info;
};

void set_error(char *err, size_t len, const std::string &msg)
{
	if (err && len) { strncpy(err, msg.c_str(), len - 1); err[len - 1] = 0; }
}

// ---------------------------------------------------------------------------------------------
// Lecture d'un .cdi (DiscJuggler 2, 3, 3.5 et 4)
// ---------------------------------------------------------------------------------------------

constexpr uint32_t CDI_V2 = 0x80000004, CDI_V3 = 0x80000005, CDI_V35 = 0x80000006;
// Flycast place la 1re piste d'un CD à la position 150 (2 s) et ajoute, devant la dernière piste de
// données d'un CD multisession (MIL-CD / selfboot), l'écart entre sessions : 6750 + 4500 + 150.
constexpr uint32_t FIRST_TRACK_FAD = 150;
constexpr uint32_t SESSION_GAP = 6750 + 4500 + 150;
constexpr uint32_t STANDARD_PREGAP = 150;

struct cdi_track
{
	uint32_t mode = 0;          // 0 audio, 1 mode 1, 2 mode 2
	uint32_t sector_size = 0;   // 2048, 2336, 2352 ou 2448
	uint32_t pregap = 0;        // secteurs de prégap stockés avant les données
	uint32_t length = 0;        // secteurs de données
	uint32_t start_lba = 0;
	uint32_t total_length = 0;  // prégap + données (+ éventuel reste)
	uint64_t position = 0;      // début de la piste (prégap compris) dans le fichier
	uint32_t session = 0;
	uint32_t fad() const { return start_lba + pregap; }   // position sur le disque (INDEX 01)
	uint64_t data_offset() const { return position + uint64_t(pregap) * sector_size; }
};

class cdi_reader
{
public:
	explicit cdi_reader(const char *path) : m_file(fopen(path, "rb")) {}
	~cdi_reader() { if (m_file) fclose(m_file); }

	bool read_layout(std::vector<cdi_track> &tracks, std::string &error)
	{
		if (!m_file) { error = "fichier .cdi illisible"; return false; }
		fseeko(m_file, 0, SEEK_END);
		const int64_t length = ftello(m_file);
		if (length < 8) { error = "fichier .cdi trop court"; return false; }
		uint32_t version = 0, header = 0;
		fseeko(m_file, length - 8, SEEK_SET);
		if (!u32(version) || !u32(header)) { error = "fin du .cdi illisible"; return false; }
		if ((version != CDI_V2 && version != CDI_V3 && version != CDI_V35) || header == 0)
		{
			error = "version de DiscJuggler non reconnue";
			return false;
		}
		const int64_t header_pos = version == CDI_V35 ? length - int64_t(header) : int64_t(header);
		if (header_pos <= 0 || header_pos >= length) { error = "en-tête du .cdi hors du fichier"; return false; }
		fseeko(m_file, header_pos, SEEK_SET);
		uint16_t sessions = 0;
		if (!u16(sessions) || sessions == 0 || sessions > 99) { error = "nombre de sessions invalide"; return false; }

		uint64_t position = 0;
		for (uint32_t session = 0; session < sessions; session++)
		{
			uint16_t count = 0;
			if (!u16(count) || count > 99) { error = "nombre de pistes invalide"; return false; }
			for (uint32_t t = 0; t < count; t++)
			{
				cdi_track track;
				if (!read_track(version, track, error)) return false;
				if (track.total_length < uint64_t(track.length) + track.pregap)
				{
					error = "piste " + std::to_string(tracks.size() + 1) + " tronquée";
					return false;
				}
				track.position = position;
				track.session = session;
				position += uint64_t(track.total_length) * track.sector_size;
				tracks.push_back(track);
			}
			// Fin de session
			skip(12);
			if (version != CDI_V2) skip(1);
		}
		if (tracks.empty()) { error = "aucune piste"; return false; }
		if (position > uint64_t(length)) { error = "les pistes dépassent la taille du fichier"; return false; }
		return true;
	}

private:
	FILE *m_file;

	bool u32(uint32_t &v) { return fread(&v, 4, 1, m_file) == 1; }   // le .cdi est en petit-boutiste, comme l'iPhone
	bool u16(uint16_t &v) { return fread(&v, 2, 1, m_file) == 1; }
	bool u8(uint8_t &v) { return fread(&v, 1, 1, m_file) == 1; }
	void skip(long n) { fseeko(m_file, n, SEEK_CUR); }

	bool read_track(uint32_t version, cdi_track &track, std::string &error)
	{
		static const uint8_t start_mark[10] = { 0, 0, 0x01, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0xFF };
		uint32_t value = 0;
		if (!u32(value)) { error = "en-tête de piste illisible"; return false; }
		if (value != 0) skip(8);   // données en plus (DiscJuggler 3.00.780 et suivants)
		for (int i = 0; i < 2; i++)
		{
			uint8_t mark[10];
			if (fread(mark, 10, 1, m_file) != 1 || memcmp(mark, start_mark, 10) != 0)
			{
				error = "marque de début de piste absente";
				return false;
			}
		}
		skip(4);
		uint8_t name_length = 0;
		if (!u8(name_length)) { error = "en-tête de piste illisible"; return false; }
		skip(name_length + 11 + 4 + 4);
		if (!u32(value)) { error = "en-tête de piste illisible"; return false; }
		if (value == 0x80000000) skip(8);   // DiscJuggler 4
		skip(2);
		uint32_t sector_code = 0;
		bool ok = u32(track.pregap) && u32(track.length);
		skip(6);
		ok = ok && u32(track.mode);
		skip(12);
		ok = ok && u32(track.start_lba) && u32(track.total_length);
		skip(16);
		ok = ok && u32(sector_code);
		if (!ok) { error = "en-tête de piste illisible"; return false; }
		switch (sector_code)
		{
			case 0: track.sector_size = 2048; break;
			case 1: track.sector_size = 2336; break;
			case 2: track.sector_size = 2352; break;
			case 4: track.sector_size = 2448; break;
			default: error = "taille de secteur inconnue"; return false;
		}
		if (track.mode > 2) { error = "type de piste inconnu"; return false; }
		skip(29);
		if (version != CDI_V2)
		{
			skip(5);
			if (!u32(value)) { error = "en-tête de piste illisible"; return false; }
			if (value == 0xffffffff) skip(78);   // données en plus (DiscJuggler 3.00.780 et suivants)
		}
		return true;
	}
};

// Type de piste CHD correspondant à une piste du .cdi (types lus par Flycast)
const char *chd_track_type(const cdi_track &t)
{
	if (t.mode == 0) return t.sector_size == 2352 ? "AUDIO" : nullptr;
	switch (t.sector_size)
	{
		case 2048: return "MODE1";                                   // données « cuites », mode 1 ou 2
		case 2336: return t.mode == 2 ? "MODE2" : nullptr;
		case 2352: return t.mode == 1 ? "MODE1_RAW" : "MODE2_RAW";
		default: return nullptr;                                     // 2448 (sous-code) : non géré
	}
}

// Construit la table des pistes du CHD de sorte que chaque piste se retrouve, pour Flycast, exactement
// à la position qu'elle a sur le disque d'origine (les selfboot contiennent des adresses absolues).
bool parse_cdi(const char *path, cdrom_file::toc &toc, cdrom_file::track_input_info &info, std::string &error)
{
	std::vector<cdi_track> tracks;
	cdi_reader reader(path);
	if (!reader.read_layout(tracks, error)) return false;
	if (tracks.size() > cdrom_file::MAX_TRACKS) { error = "trop de pistes"; return false; }

	toc = cdrom_file::toc();
	info.reset();
	toc.numtrks = uint32_t(tracks.size());
	toc.numsessions = 1;   // comme chdman pour un .cue : les sessions se déduisent de la disposition
	toc.flags = 0;

	uint32_t previous_end = FIRST_TRACK_FAD;
	for (size_t i = 0; i < tracks.size(); i++)
	{
		const cdi_track &c = tracks[i];
		const char *type = chd_track_type(c);
		if (!type) { error = "piste " + std::to_string(i + 1) + " d'un type non pris en charge"; return false; }
		if (c.data_offset() > UINT32_MAX) { error = "fichier .cdi trop grand"; return false; }

		cdrom_file::track_info &ti = toc.tracks[i];
		ti = cdrom_file::track_info();
		cdrom_file::convert_type_string_to_track_info(type, &ti);
		cdrom_file::convert_type_string_to_pregap_info(type, &ti);
		ti.pgdatasize = 0;              // le prégap n'est pas stocké : il ne prend que de la place sur le disque
		ti.subtype = ti.pgsub = cdrom_file::CD_SUB_NONE;
		ti.subsize = ti.pgsubsize = 0;
		ti.frames = c.length;
		ti.session = 0;

		// Prégap à déclarer pour que Flycast place la piste à sa position d'origine
		const uint32_t target = c.fad();
		const bool lastDataOfMulti = (i == tracks.size() - 1) && tracks.size() > 1 && c.mode != 0;
		if (target < previous_end) { error = "pistes qui se chevauchent"; return false; }
		uint32_t distance = target - previous_end;
		uint32_t pregap = distance;
		if (lastDataOfMulti)
		{
			// Flycast ajoute lui-même l'écart entre sessions : SESSION_GAP - min(prégap, 150)
			const uint32_t base = SESSION_GAP - STANDARD_PREGAP;
			if (distance == base) pregap = 0;
			else if (distance >= SESSION_GAP) pregap = distance - base;
			else { error = "disposition des sessions inhabituelle"; return false; }
			const uint32_t placed = previous_end + pregap + SESSION_GAP - std::min(pregap, STANDARD_PREGAP);
			if (placed != target) { error = "position de la piste de données impossible à reproduire"; return false; }
		}
		ti.pregap = pregap;

		info.track[i].fname = path;
		info.track[i].offset = uint32_t(c.data_offset());
		info.track[i].swap = (c.mode == 0);   // audio du .cdi en petit-boutiste, CHD en gros-boutiste
		previous_end = target + c.length;
	}
	return true;
}

// Relit dans le .chd le début, le milieu et la fin de chaque piste et les compare au .cdi :
// la conversion n'est acceptée que si les données sont identiques, octet pour octet.
bool compare_with_source(const char *chd_path, const cdrom_file::toc &toc,
                         const cdrom_file::track_input_info &info, std::string &error)
{
	chd_file chd;
	if (chd.open(chd_path)) { error = "relecture du .chd impossible"; return false; }
	FILE *src = fopen(info.track[0].fname.c_str(), "rb");
	if (!src) { error = "relecture du .cdi impossible"; return false; }
	std::vector<uint8_t> frame(cdrom_file::FRAME_SIZE), original(cdrom_file::MAX_SECTOR_DATA);
	uint64_t chd_frame = 0;
	bool ok = true;
	for (uint32_t t = 0; t < toc.numtrks && ok; t++)
	{
		const cdrom_file::track_info &ti = toc.tracks[t];
		const uint32_t size = ti.datasize;
		for (uint32_t sample : { 0u, ti.frames / 2, ti.frames - 1 })
		{
			if (ti.frames == 0) break;
			if (chd.read_bytes((chd_frame + sample) * cdrom_file::FRAME_SIZE, frame.data(), cdrom_file::FRAME_SIZE)) { ok = false; break; }
			fseeko(src, off_t(info.track[t].offset) + off_t(sample) * size, SEEK_SET);
			if (fread(original.data(), size, 1, src) != 1) { ok = false; break; }
			if (info.track[t].swap)
				for (uint32_t i = 0; i + 1 < size; i += 2) std::swap(original[i], original[i + 1]);
			if (memcmp(frame.data(), original.data(), size) != 0) { ok = false; break; }
		}
		chd_frame += ti.frames + ti.extraframes;
		if (!ok) error = "données différentes sur la piste " + std::to_string(t + 1);
	}
	fclose(src);
	return ok;
}

// Lecture d'une image .iso brute (DVD) pour le compresseur, comme « chdman createdvd »
class dvd_compressor : public chd_file_compressor
{
public:
	explicit dvd_compressor(FILE *file, uint64_t size) : m_file(file), m_size(size) { }
	bool failed = false;

	uint32_t read_data(void *dest, uint64_t offset, uint32_t length) override
	{
		if (offset >= m_size) return 0;
		if (offset + length > m_size) length = uint32_t(m_size - offset);
		if (fseeko(m_file, off_t(offset), SEEK_SET) != 0) { failed = true; return 0; }
		const size_t got = fread(dest, 1, length, m_file);
		if (got != length) failed = true;
		return uint32_t(got);
	}

private:
	FILE *m_file;
	uint64_t m_size;
};

} // namespace

// Convertit une image .iso en .chd « DVD » (secteurs de 2048 octets), avec la taille de bloc et les compressions données.
static int create_dvd(const char *input, const char *output, uint32_t hunk, const chd_codec_type (&compression)[4],
                      retrova_chd_progress progress, void *context, char *err, size_t errlen)
{
	constexpr uint32_t sector = 2048;
	FILE *src = fopen(input, "rb");
	if (!src) { set_error(err, errlen, "Image .iso illisible."); return -1; }
	fseeko(src, 0, SEEK_END);
	const uint64_t size = uint64_t(ftello(src));
	if (size == 0 || size % sector != 0)
	{
		fclose(src);
		set_error(err, errlen, "Image .iso inattendue (taille qui n'est pas un multiple de 2048 octets).");
		return -1;
	}
	auto chd = std::make_unique<dvd_compressor>(src, size);
	std::error_condition e = chd->create(output, size, hunk, sector, compression);
	if (e) { fclose(src); set_error(err, errlen, "Création du .chd impossible : " + e.message()); return -1; }
	e = chd->write_metadata(DVD_METADATA_TAG, 0, "");
	if (e) { chd->close(); fclose(src); osd_file::remove(output); set_error(err, errlen, "Métadonnées DVD : " + e.message()); return -1; }

	chd->compress_begin();
	double complete = 0, ratio = 0;
	auto lastReport = std::chrono::steady_clock::now();
	while ((e = chd->compress_continue(complete, ratio)) == chd_file::error::WALKING_PARENT || e == chd_file::error::COMPRESSING)
	{
		if (chd->failed) break;
		auto now = std::chrono::steady_clock::now();
		if (now - lastReport < std::chrono::milliseconds(150)) continue;
		lastReport = now;
		if (progress && !progress(context, complete, ratio))
		{
			chd->close(); fclose(src); osd_file::remove(output);
			set_error(err, errlen, "Conversion annulée.");
			return -2;
		}
	}
	const bool failed = chd->failed;
	chd->close();
	fclose(src);
	if (e || failed)
	{
		osd_file::remove(output);
		set_error(err, errlen, failed ? "Lecture de l'image .iso impossible." : "Erreur de compression : " + e.message());
		return -1;
	}
	if (progress) progress(context, 1.0, ratio);
	return 0;
}

// PS2, PSP : réglages par défaut de « chdman createdvd » (blocs de 4096 octets, LZMA / zlib / Huffman / FLAC).
extern "C" int retrova_chd_create_dvd(const char *input, const char *output,
                                      retrova_chd_progress progress, void *context,
                                      char *err, size_t errlen)
{
	const chd_codec_type compression[4] = { CHD_CODEC_LZMA, CHD_CODEC_ZLIB, CHD_CODEC_HUFFMAN, CHD_CODEC_FLAC };
	return create_dvd(input, output, 4096, compression, progress, context, err, errlen);
}

// PS3 : Zstandard seul, bien plus rapide à relire que LZMA (le jeu lit beaucoup en continu, et le moteur décompresse
// un bloc à la fois) ; blocs de 32 Ko, qui compensent la compression un peu moins forte.
extern "C" int retrova_chd_create_bluray(const char *input, const char *output,
                                         retrova_chd_progress progress, void *context,
                                         char *err, size_t errlen)
{
	const chd_codec_type compression[4] = { CHD_CODEC_ZSTD, CHD_CODEC_NONE, CHD_CODEC_NONE, CHD_CODEC_NONE };
	return create_dvd(input, output, 32 * 1024, compression, progress, context, err, errlen);
}

extern "C" int retrova_chd_create_cd(const char *input, const char *output,
                                     retrova_chd_progress progress, void *context,
                                     char *err, size_t errlen)
{
	cdrom_file::track_input_info track_info;
	cdrom_file::toc toc = { 0 };
	std::string name(input);
	std::string ext = name.size() > 4 ? name.substr(name.size() - 4) : "";
	std::transform(ext.begin(), ext.end(), ext.begin(), ::tolower);
	const bool isCDI = (ext == ".cdi");
	std::error_condition e;
	if (isCDI)
	{
		std::string reason;
		if (!parse_cdi(input, toc, track_info, reason)) { set_error(err, errlen, "Image .cdi non prise en charge : " + reason); return -1; }
	}
	else
	{
		e = cdrom_file::parse_toc(input, toc, track_info);
		if (e) { set_error(err, errlen, "Image de disque illisible : " + e.message()); return -1; }
	}

	if (toc.flags & cdrom_file::CD_FLAG_GDROM)
	{
		e = cdrom_file::adjust_high_density_area(toc, track_info);
		if (e) { set_error(err, errlen, "Zone haute densité GD-ROM : " + e.message()); return -1; }
	}

	uint32_t totalsectors = 0;
	for (int t = 0; t < toc.numtrks; t++)
	{
		cdrom_file::track_info &ti = toc.tracks[t];
		int padded = (ti.frames + cdrom_file::TRACK_PADDING - 1) / cdrom_file::TRACK_PADDING;
		ti.extraframes = padded * cdrom_file::TRACK_PADDING - ti.frames;
		totalsectors += ti.frames + ti.extraframes;
	}

	// Compression par défaut de chdman pour les CD : LZMA, zlib, FLAC (audio)
	const chd_codec_type compression[4] = { CHD_CODEC_CD_LZMA, CHD_CODEC_CD_ZLIB, CHD_CODEC_CD_FLAC, CHD_CODEC_NONE };
	auto chd = std::make_unique<cd_compressor>(toc, track_info);
	e = chd->create(output, uint64_t(totalsectors) * cdrom_file::FRAME_SIZE,
	                cdrom_file::FRAMES_PER_HUNK * cdrom_file::FRAME_SIZE, cdrom_file::FRAME_SIZE, compression);
	if (e) { set_error(err, errlen, "Création du .chd impossible : " + e.message()); return -1; }

	e = cdrom_file::write_metadata(chd.get(), toc);
	if (e) { chd->close(); osd_file::remove(output); set_error(err, errlen, "Métadonnées CD : " + e.message()); return -1; }

	chd->compress_begin();
	double complete = 0, ratio = 0;
	auto lastReport = std::chrono::steady_clock::now();
	while ((e = chd->compress_continue(complete, ratio)) == chd_file::error::WALKING_PARENT || e == chd_file::error::COMPRESSING)
	{
		if (chd->failed) break;
		auto now = std::chrono::steady_clock::now();
		if (now - lastReport < std::chrono::milliseconds(150)) continue;
		lastReport = now;
		if (progress && !progress(context, complete, ratio))
		{
			chd->close(); osd_file::remove(output);
			set_error(err, errlen, "Conversion annulée.");
			return -2;
		}
	}
	if (e || chd->failed)
	{
		chd->close(); osd_file::remove(output);
		set_error(err, errlen, chd->failed ? "Lecture d'une piste impossible (fichier .bin manquant ?)" : "Erreur de compression : " + e.message());
		return -1;
	}
	chd->close();
	if (isCDI)
	{
		std::string reason;
		if (!compare_with_source(output, toc, track_info, reason))
		{
			osd_file::remove(output);
			set_error(err, errlen, "Contrôle du .chd échoué (" + reason + "), l'original est conservé.");
			return -1;
		}
	}
	if (progress) progress(context, 1.0, ratio);
	return 0;
}

// Relit tout le .chd (chaque bloc est décompressé et son CRC contrôlé) et compare l'empreinte SHA-1
// des données à celle calculée pendant la conversion : le fichier est intact et complet.
extern "C" int retrova_chd_verify(const char *path, retrova_chd_progress progress, void *context,
                                  char *err, size_t errlen)
{
	chd_file chd;
	std::error_condition e = chd.open(path);
	if (e) { set_error(err, errlen, "Ouverture du .chd impossible : " + e.message()); return -1; }
	const uint32_t hunkbytes = chd.hunk_bytes();
	const uint32_t hunks = chd.hunk_count();
	uint64_t remaining = chd.logical_bytes();
	std::vector<uint8_t> buffer(hunkbytes);
	util::sha1_creator sha;
	auto lastReport = std::chrono::steady_clock::now();
	for (uint32_t h = 0; h < hunks && remaining > 0; h++)
	{
		e = chd.read_hunk(h, buffer.data());
		if (e) { set_error(err, errlen, "Bloc " + std::to_string(h) + " illisible : " + e.message()); return -1; }
		uint32_t len = uint32_t(std::min<uint64_t>(hunkbytes, remaining));
		sha.append(buffer.data(), len);
		remaining -= len;
		auto now = std::chrono::steady_clock::now();
		if (progress && now - lastReport >= std::chrono::milliseconds(150))
		{
			lastReport = now;
			if (!progress(context, double(h) / double(hunks), 0)) { set_error(err, errlen, "Vérification annulée."); return -2; }
		}
	}
	if (sha.finish() != chd.raw_sha1()) { set_error(err, errlen, "Empreinte SHA-1 différente : le .chd est abîmé."); return -1; }
	if (progress) progress(context, 1.0, 0);
	return 0;
}
