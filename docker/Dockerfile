# R 4.4.1, LakeEnsemblR 1.2.9 and the four lake models. Build from the repository root:
#   docker buildx build --platform linux/amd64 --provenance=false --sbom=false \
#     -t ler-isimip4:0.6 --load docker

# ---- Stage 1: GLM 3.1.0 from source with patches/GLM3_*.patch (docs/methods.md) ----
FROM rocker/r-ver:4.4.1@sha256:78cb94ce2db23aaaf7b546450fcf70b5a3f2ace5a9b5fa1f87217da329211312 AS glm
RUN apt-get update \
 && apt-get install -y --no-install-recommends curl ca-certificates patch make libnetcdf-dev \
 && rm -rf /var/lib/apt/lists/*
COPY glm_sources.txt patches/GLM3_daily_shortwave.patch patches/GLM3_ice_turbulent_wind.patch \
     patches/GLM3_snow_water_once.patch patches/GLM3_open_water_freezing.patch \
     patches/GLM3_single_layer.patch patches/GLM3_no_restart_under_ice.patch \
     patches/GLM3_frazil_iceoff_heat.patch /tmp/glm/
# glm_sources.txt: folder, repository, commit, sha256 of the codeload archive
RUN cd /tmp/glm \
 && while read -r dir repo sha sum; do \
      curl -sSL --fail "https://codeload.github.com/$repo/tar.gz/$sha" -o $dir.tar.gz \
      && echo "$sum  $dir.tar.gz" | sha256sum -c - \
      && mkdir $dir && tar -xzf $dir.tar.gz -C $dir --strip-components=1 || exit 1; \
    done < glm_sources.txt \
 && cd /tmp/glm/GLM \
 && patch -p1 --fuzz=0 < /tmp/glm/GLM3_daily_shortwave.patch \
 && patch -p1 --fuzz=0 < /tmp/glm/GLM3_ice_turbulent_wind.patch \
 && patch -p1 --fuzz=0 < /tmp/glm/GLM3_snow_water_once.patch \
 && patch -p1 --fuzz=0 < /tmp/glm/GLM3_open_water_freezing.patch \
 && patch -p1 --fuzz=0 < /tmp/glm/GLM3_single_layer.patch \
 && patch -p1 --fuzz=0 < /tmp/glm/GLM3_no_restart_under_ice.patch \
 && patch -p1 --fuzz=0 < /tmp/glm/GLM3_frazil_iceoff_heat.patch \
 && cd /tmp/glm/libutil && make F90=gfortran \
 && cd /tmp/glm/libaed2 && make F90=gfortran \
 && cd /tmp/glm/GLM \
 && make WITH_PLOTS=false WITH_XPLOTS=false AED2=true FABM=false USE_DL=false \
      UTILDIR=/tmp/glm/libutil AED2DIR=/tmp/glm/libaed2 AED2PLS=/tmp/glm/none \
      FC=gfortran F90=gfortran EXTRA_FLAGS=-fcommon \
 && mkdir -p /opt/glm && cp /tmp/glm/GLM/glm /opt/glm/glm \
 && { echo "GLM 3.1.0 with seven fixes, built $(date -u +%F)"; \
      echo "sources (folder repository commit sha256-of-archive):"; cat /tmp/glm/glm_sources.txt; \
      echo "patches (applied in this order):"; cd /tmp/glm && sha256sum GLM3_daily_shortwave.patch GLM3_ice_turbulent_wind.patch \
        GLM3_snow_water_once.patch GLM3_open_water_freezing.patch GLM3_single_layer.patch \
        GLM3_no_restart_under_ice.patch GLM3_frazil_iceoff_heat.patch; \
      echo "compilers: $(gcc --version | head -1); $(gfortran --version | head -1)"; \
      echo "make: WITH_PLOTS=false WITH_XPLOTS=false AED2=true FABM=false USE_DL=false EXTRA_FLAGS=-fcommon"; \
      echo "binary:"; sha256sum /opt/glm/glm; } > /opt/glm/PROVENANCE.txt

# ---- Stage 2: the run environment ----
FROM rocker/r-ver:4.4.1@sha256:78cb94ce2db23aaaf7b546450fcf70b5a3f2ace5a9b5fa1f87217da329211312

RUN apt-get update \
 && apt-get install -y --no-install-recommends curl ca-certificates \
      libnetcdf-dev netcdf-bin libxml2-dev \
 && rm -rf /var/lib/apt/lists/*

# CRAN packages; the base image points to the CRAN snapshot of 2024-10-30
RUN install2.r --error --skipinstalled --ncpus -1 \
      FME MBA RColorBrewer RSQLite XML adagio akima chron colorRamps configr \
      dplyr ggplot2 gridExtra import lazyeval lubridate ncdf4 patchwork plyr \
      readr reshape2 rlang tidyr zoo \
      RNetCDF data.table yaml jsonlite

# GitHub packages pinned to commits: the refs LakeEnsemblR 1.2.9 asks for,
# installed from source tarballs in dependency order
COPY github_packages.txt /tmp/github_packages.txt
RUN while read -r repo sha; do \
      curl -sSL --fail "https://codeload.github.com/$repo/tar.gz/$sha" -o /tmp/pkg.tar.gz \
      && R CMD INSTALL /tmp/pkg.tar.gz && rm /tmp/pkg.tar.gz || exit 1; \
    done < /tmp/github_packages.txt

# Run-time libraries of RNetCDF and the model binaries; the binaries' bundled libm.so.6 is removed
RUN apt-get update \
 && apt-get install -y --no-install-recommends libudunits2-0 libgd3 libcurl3-gnutls \
 && rm -rf /var/lib/apt/lists/* \
 && cd /usr/local/lib/R/site-library \
 && rm GLM3r/extbin/nixGLM/libm.so.6 GOTMr/extbin/nix/libm.so.6 FLakeR/extbin/nix/libm.so.6

# LakeEnsemblR and gotmtools reinstalled with their patches (docs/methods.md), kept in /opt/patches
COPY patches /tmp/patches
RUN apt-get update \
 && apt-get install -y --no-install-recommends patch \
 && rm -rf /var/lib/apt/lists/* \
 && for x in "aemon-j/LakeEnsemblR LakeEnsemblR_simstrat_kw_folder.patch" \
             "aemon-j/gotmtools gotmtools_calc_cc.patch"; do \
      set -- $x; sha=$(awk -v r="$1" '$1 == r {print $2}' /tmp/github_packages.txt); \
      [ -n "$sha" ] \
      && curl -sSL --fail "https://codeload.github.com/$1/tar.gz/$sha" -o /tmp/pkg.tar.gz \
      && mkdir /tmp/pkg && tar -xzf /tmp/pkg.tar.gz -C /tmp/pkg --strip-components=1 \
      && patch -d /tmp/pkg -p1 --fuzz=0 < /tmp/patches/$2 \
      && R CMD INSTALL /tmp/pkg \
      && rm -rf /tmp/pkg /tmp/pkg.tar.gz || exit 1; \
    done \
 && mkdir -p /opt/patches && cp /tmp/patches/*.patch /opt/patches/ && rm -rf /tmp/patches

# GLM 3.1.0 of stage 1 replaces GLM3r's binary, which is kept in /opt/glm/glm3r-3.1.1
COPY --from=glm /opt/glm /opt/glm
RUN cd /usr/local/lib/R/site-library/GLM3r \
 && mkdir -p /opt/glm/glm3r-3.1.1 \
 && mv exec/nixglm /opt/glm/glm3r-3.1.1/nixglm \
 && mv extbin/nixGLM /opt/glm/glm3r-3.1.1/lib \
 && mkdir extbin/nixGLM \
 && cp /opt/glm/glm exec/nixglm \
 && if ldd exec/nixglm | grep -q "not found"; then ldd exec/nixglm; exit 1; fi

# Versions of the R and system packages, sha256 of the model binaries
RUN Rscript -e 'ip = installed.packages(); \
      write.csv(ip[, c("Package", "Version", "LibPath")], "/opt/r_packages.csv", row.names = FALSE)' \
 && dpkg-query -W -f '${Package} ${Version} ${Architecture}\n' | LC_ALL=C sort > /opt/system_packages.txt \
 && sha256sum /usr/local/lib/R/site-library/GLM3r/exec/nixglm \
      /usr/local/lib/R/site-library/FLakeR/exec/nixflake \
      /usr/local/lib/R/site-library/GOTMr/exec/nixgotm \
      /usr/local/lib/R/site-library/SimstratR/exec/simstrat_linux_301 > /opt/model_binaries.sha256

# Mount points for the data folder and the code
RUN mkdir -p /data /work
WORKDIR /work

# Ignore personal R startup files and library
ENV R_PROFILE_USER=/dev/null R_ENVIRON_USER=/dev/null R_LIBS_USER=/usr/local/lib/R/site-library

# BLAS and OpenMP single-threaded
ENV OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1
