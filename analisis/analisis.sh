#!/bin/bash
# ==========================================
# Script de Análisis Automatizado - AMBER
# Puedes cambiar los valores de np en mpirun al numero total de cores de tu computadora.
# ==========================================

VERDE='\033[0;32m'
ROJO='\033[0;31m'
AZUL='\033[1;34m'
CYAN='\033[0;36m'
AMA='\033[0;33m'
NC='\033[0m'

echo -e "${CYAN} \n Hola morrito, vamos a hacer el analisis de tu dinamica molecular. Espero que tus archivos esten ordenados y nombrados como md_01.nc, md_02.nc ... md_99.nc, no puedo manejar mas de cien archivos, pero si quieres corregir eso, programame tu, inutil de kgada.${NC}"
sleep 10s

echo -e "${AMA} \n Perdon me deje llevar, quise decir, estimado usuario. Vamos a hacer un analisis de tu dinamica molecular de amber, asegurate de que el nombre de tus archivos es correcta. Leo 01, 02... 10.${NC}"
sleep 6s
# Funciones de ayuda
error_exit() { echo -e "${ROJO}ERROR: $1${NC}" >&2; exit 1; }
exito() { echo -e "${VERDE}✓ $1${NC}"; }
advertencia() { echo -e "${AMA}ADVERTENCIA: $1${NC}"; }

# 1. VALIDACIONES
echo -e "\n${AZUL}[1/4] Verificando archivos necesarios...${NC}"
[ -f "../system.prmtop" ] || error_exit "No se encontró system.prmtop en ../"
NUM_ARCHIVOS=$(ls ../md_*.nc 2>/dev/null | wc -l)
[ $NUM_ARCHIVOS -eq 0 ] && error_exit "No se encontraron trayectorias md_*.nc"
exito "Archivos base listos ($NUM_ARCHIVOS archivos .nc)"

# 2. RENOMBRADO AUTOMÁTICO (Solo si es necesario)
ARCHIVOS_MALOS=$(ls ../md_[0-9].nc 2>/dev/null | wc -l)
if [ $ARCHIVOS_MALOS -gt 0 ]; then
    for f in ../md_[0-9].nc; do
        [ -f "$f" ] || continue
        num=$(echo $f | sed 's/.*md_\([0-9]\)\.nc/\1/')
        nuevo="../md_$(printf "%02d" $num).nc"
        mv "$f" "$nuevo"
    done
    exito "Nomenclatura corregida a dos dígitos."
fi

# ============================================================================
# PASO 1: LIMPIEZA Y MÉTRICAS BÁSICAS
# ============================================================================
echo -e "\n${AZUL}▶ Paso 1: RMSD, RMSF y Radio de Giro + Limpieza${NC}"
mkdir -p ../01_RMSDFROG
cd ../01_RMSDFROG || exit

cat > 1_rmsdfrog.in << EOF
parm ../system.prmtop
trajin ../md_*.nc
autoimage
strip :WAT,Na+,Cl- outprefix limpia
trajout ../trayectoria_limpia.nc
rms fit_prot @CA first
rms rmsd_prot @CA out rmsd_prot.dat
rms rmsd_lig :LIG out rmsd_lig.dat nofit
atomicfluct out rmsf_prot.dat @CA byres
radgyr out rog_prot.dat @CA
run
quit
EOF

cpptraj -i 1_rmsdfrog.in
mv limpia.system.prmtop ../ 2>/dev/null
exito "Trayectoria limpia generada en ../trayectoria_limpia.nc"

# Volvemos a la base de análisis
cd ..
pwd

# ============================================================================
# PASO 2: CLUSTERING (Lo adelantamos para sacar info)
# ============================================================================
echo -e "\n${AZUL}▶ Paso 2: Análisis de Clustering${NC}"
mkdir -p 02_Cluster
cd 02_Cluster || exit

cat > 2_HCluster.in << EOF
parm ../limpia.system.prmtop
trajin ../trayectoria_limpia.nc
cluster C1 hieragglo clusters 5 rms @CA out cluster_info.dat repout REPRESENTATIVE repfmt pdb
run
quit
EOF

# Guardamos el output en un archivo para extraer la info "con estilo"
mpirun -np 6 cpptraj.MPI -i 2_HCluster.in > cluster_output.log 2>&1
exito "Clustering completado. Extrayendo parámetros reales..."
#cat cluster_output.log
pwd
tail -n 20 cluster_output.log 
echo -e "${ROJO} Deten aqui para debuggear 10s"

sleep 5s

# ============================================================================
# EXTRAER PARÁMETROS DEL LOG DEL CLUSTER (ESTO ES PONERSE CHINGÓN)
# ============================================================================
# Buscamos la línea: "reading 1725 of 1725"

TOTAL_FRAMES=$(grep -oP 'reading \K[0-9]+' cluster_output.log | head -n 1)
echo TOTAL_FRAMES: $TOTAL_FRAMES
# Buscamos la línea: "Mask [@CA] corresponds to 1374 atoms"
NUM_AMINOACIDOS=$(grep "Mask \[@CA\]" cluster_output.log | awk '{print $5}')
# Info de la topología limpia
INFO_TOP=$(echo "list parm" | cpptraj -p ../limpia.system.prmtop | grep "Atoms:")
NUM_ATOMOS=$(echo "$INFO_TOP" | awk '{print $2}')
NUM_RESIDUOS=$(echo "$INFO_TOP" | awk '{print $4}')
# Detectar ligando
TIENE_LIG_COUNT=$(echo "resinfo *" | cpptraj -p ../limpia.system.prmtop | grep -c "LIG")

# Cálculo de intervalo para MMPBSA (aprox 200 frames)
if [ "$TOTAL_FRAMES" -gt 200 ]; then
    INTERVALO_MMPBSA=$((TOTAL_FRAMES / 200))
else
    INTERVALO_MMPBSA=1
fi

echo -e "\n${AMA}══════════════ RESUMEN DEL SISTEMA LIMPIO ══════════════${NC}"
echo -e "  Átomos (sin agua):      $NUM_ATOMOS"
echo -e "  Residuos totales:       $NUM_RESIDUOS"
echo -e "  Aminoácidos (@CA):      $NUM_AMINOACIDOS"
echo -e "  Frames totales:         $TOTAL_FRAMES"
echo -e "  Ligando detectado:      $([ $TIENE_LIG_COUNT -gt 0 ] && echo -e "${VERDE}SÍ${NC}" || echo -e "${ROJO}NO${NC}")"
echo -e "  MMPBSA sugerido:        Intervalo $INTERVALO_MMPBSA"
echo -e "${AMA}════════════════════════════════════════════════════════${NC}"


echo -e "${ROJO} Detener aqui para debug... 10 segundos."
#sleep 10s

# ============================================================================
# PASO 3: PUENTES DE HIDRÓGENO
# ============================================================================
cd ..
echo -e "\n${AZUL}▶ Paso 3: Análisis de Puentes de Hidrógeno${NC}"
if [ $TIENE_LIG_COUNT -gt 0 ]; then
    mkdir -p 03_HBonds && cd 03_HBonds
    cat > 03_HBonds.in << EOF
parm ../limpia.system.prmtop
trajin ../trayectoria_limpia.nc
hbond Interacciones :LIG out hb_series.dat avgout hb_avg.dat
run
quit
EOF
    cpptraj -i 03_HBonds.in > /dev/null 2>&1
    exito "HBonds completados."
    cd ..
else
    advertencia "Sin ligando, nos saltamos HBonds."
fi

# ============================================================================
# PASO 4: PCA
# ============================================================================
echo -e "\n${AZUL}▶ Paso 4: Análisis de Componentes Principales (PCA)${NC}"
mkdir -p 04_PCA && cd 04_PCA
cat > pca.in << EOF
parm ../limpia.system.prmtop
trajin ../trayectoria_limpia.nc
rms first @CA
average crdset PROMEDIO
run
crdaction PROMEDIO matrix covar name COVAR @CA
runanalysis diagmatrix COVAR vecs 3 name EVECS out evecs.dat
crdaction PROMEDIO projection PC1_2 modes EVECS beg 1 end 2 @CA out pca_puntos.dat
run
quit
EOF
cpptraj -i pca.in > /dev/null 2>&1
exito "PCA completado."
cd ..

# ============================================================================
# PASO 5: MM-PBSA (Solo si hay ligando)
# ============================================================================
if [ $TIENE_LIG_COUNT -gt 0 ]; then
    echo -e "\n${AZUL}▶ Paso 5: Energía Libre (MM-GBSA)${NC}"
    mkdir -p 05_DeltaG && cd 05_DeltaG
    # ELIMINAR ARCHIVOS PREVIOS para que ante-MMPBSA.py no se queje
    echo "  Limpiando archivos de corridas anteriores..."
    rm -f complex.prmtop receptor.prmtop ligand.prmtop mmpbsa.in *.log *.dat
    # Preparar topologías de MMPBSA
    ante-MMPBSA.py -p ../system.prmtop -c complex.prmtop -r receptor.prmtop \
                   -l ligand.prmtop -s :WAT,Na+,Cl- -n :LIG > /dev/null
    
    ENDFRAME=$TOTAL_FRAMES # MMPBSA.py suele manejar bien el conteo
    
    cat > mmpbsa.in << EOF
&general
  startframe=1, endframe=$ENDFRAME, interval=$INTERVALO_MMPBSA,
  keep_files=0,
/
&gb
  igb=5, saltcon=0.150,
/
EOF
    echo "  Lanzando MMPBSA... (Esto va para largo, ve por un café)"
    mpirun -np 6 MMPBSA.py.MPI -O -i mmpbsa.in -o FINAL_RESULTS_MMPBSA.dat -sp ../limpia.system.prmtop \
              -cp complex.prmtop -rp receptor.prmtop -lp ligand.prmtop \
              -y ../trayectoria_limpia.nc > mmpbsa.log 2>&1
    exito "MMPBSA finalizado."
    tail -n 20 FINAL_RESULTS_MMPBSA.dat
    cd ..
fi

echo -e "\n${VERDE}¡Listo pa! Todo analizado. A graficar en Grace o Python.${NC}"
exit
