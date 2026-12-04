// Rétrova — conversion d'une image de disque (.cue/.bin, .gdi, .iso, .toc, .nrg) en .chd,
// avec le moteur CHD de MAME (même résultat que « chdman createcd »).
#include "retrova_chd.h"

#include "cdrom.h"
#include "chd.h"
#include "corefile.h"
#include "ioprocs.h"
#include "osdcore.h"
#include "osdfile.h"
#include "hashing.h"

#include <chrono>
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

} // namespace

extern "C" int retrova_chd_create_cd(const char *input, const char *output,
                                     retrova_chd_progress progress, void *context,
                                     char *err, size_t errlen)
{
	cdrom_file::track_input_info track_info;
	cdrom_file::toc toc = { 0 };
	std::error_condition e = cdrom_file::parse_toc(input, toc, track_info);
	if (e) { set_error(err, errlen, "Image de disque illisible : " + e.message()); return -1; }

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
