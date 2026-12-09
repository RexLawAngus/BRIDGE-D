# Run with working directory set to this standalone analysis directory.
options(stringsAsFactors=FALSE, warn=1)
script_arg <- grep('^--file=',commandArgs(FALSE),value=TRUE)
if(length(script_arg)) setwd(dirname(normalizePath(sub('^--file=','',script_arg[1]))))
if(.Platform$OS.type=='windows') suppressWarnings(Sys.setlocale('LC_CTYPE','English_United States.utf8'))
if(dir.exists('.rlib')) .libPaths(c(normalizePath('.rlib'),.libPaths()))
seed <- 20261127
set.seed(seed)
dir.create('outputs', showWarnings=FALSE)
required <- c('EGAnet','psych','jsonlite')
missing <- required[!vapply(required, requireNamespace, logical(1), quietly=TRUE)]
if(length(missing)) stop('Missing packages in local library: ',paste(missing,collapse=', '))
stopifnot(as.character(packageVersion('psych')) == '2.6.9', as.character(packageVersion('EGAnet')) == '2.2.0')
cat('psych library: ', find.package('psych'), '\n')
x <- read.csv('inputs/scored_items.csv',check.names=FALSE)
meta <- read.csv('inputs/item_metadata.csv',check.names=FALSE)
meta$reverse_keyed <- tolower(as.character(meta$reverse_keyed))=='true'
stopifnot(nrow(x)==524L,ncol(x)==49L,!anyNA(x),identical(names(x),meta$item_id))
if('--bootstrap' %in% commandArgs(TRUE)) {
  b <- EGAnet::bootEGA(x,iter=500,model='glasso',corr='spearman',seed=seed,
      ncores=1,plot.typicalStructure=FALSE,plot.itemStability=FALSE)
  saveRDS(b,'outputs/bootstrap_raw.rds')
  quit(status=0)
}
sink('outputs/analysis.log',split=TRUE)
cat('Input matrix is already reverse-scored by published Instrument.item_values; R applies no reversal.\n')
print(sessionInfo())
writeLines(capture.output(sessionInfo()),'outputs/sessionInfo.txt')
timed <- function(expr) {
  w <- character(); start <- proc.time()[['elapsed']]
  obj <- withCallingHandlers(tryCatch(force(expr),error=function(e) structure(list(message=conditionMessage(e)),class='analysis_error')),
    warning=function(e) {w <<- c(w,conditionMessage(e)); invokeRestart('muffleWarning')})
  list(value=obj,runtime_seconds=unname(proc.time()[['elapsed']]-start),warnings=unique(w))
}
ari <- function(a,b) {
  t <- table(a,b); c2 <- function(z) z*(z-1)/2
  observed <- sum(c2(t)); expected <- sum(c2(rowSums(t)))*sum(c2(colSums(t)))/c2(sum(t))
  den <- (sum(c2(rowSums(t)))+sum(c2(colSums(t))))/2-expected
  if(abs(den)<1e-15) return(1)
  (observed-expected)/den
}
tabs <- function(comm,label) {
  t <- table(community=comm,label=label)
  fish <- tryCatch(fisher.test(t,workspace=2e7),error=function(e) NULL)
  chi <- suppressWarnings(chisq.test(t,correct=FALSE))
  list(counts=as.data.frame.matrix(t),community=rownames(t),ARI=ari(comm,label),
    fisher_p=if(is.null(fish)) NULL else fish$p.value,
    fisher_status=if(is.null(fish)) 'Exact Fisher computation unavailable' else 'exact',
    chi_square_p=chi$p.value,chi_square=unname(chi$statistic),chi_square_df=unname(chi$parameter),
    minimum_expected_count=min(chi$expected),note='Item-level descriptive associations; multiple diagnostics are unadjusted.')
}
anchors <- c('phq9','sds19')
ega_results <- list(); ega_objects <- list()
for(metric in c('spearman','cor_auto')) {
  set.seed(seed)
  z <- timed(EGAnet::EGA(x,model='glasso',corr=metric,plot.EGA=FALSE))
  if(inherits(z$value,'analysis_error')) stop('EGA ',metric,': ',z$value$message)
  e <- z$value; saveRDS(e,paste0('outputs/ega_',metric,'.rds'))
  comm <- e$wc; if(!is.null(names(comm))) comm <- comm[names(x)]
  stopifnot(length(comm)==49,!anyNA(comm))
  net <- as.matrix(e$network); dimnames(net) <- list(names(x),names(x))
  neighbors <- lapply(anchors,function(id) {
    weights <- net[id,setdiff(names(x),id)]; weights <- weights[order(abs(weights),decreasing=TRUE)][1:5]
    data.frame(item_id=names(weights),partial_correlation=unname(weights))
  }); names(neighbors) <- anchors
  enrichment <- lapply(sort(unique(comm)),function(c) {
    mask <- comm==c; rev <- meta$reverse_keyed
    test <- fisher.test(table(factor(mask,levels=c(FALSE,TRUE)),factor(rev,levels=c(FALSE,TRUE))))
    list(community=unname(c),n=sum(mask),reverse_n=sum(rev[mask]),reverse_fraction=mean(rev[mask]),
      reverse_capture=sum(rev[mask])/sum(rev),enrichment_ratio=mean(rev[mask])/mean(rev),
      dedicated_reverse_only=all(rev[mask]),heavily_enriched=mean(rev[mask])>=2*mean(rev),fisher_p=test$p.value)
  })
  ega_results[[metric]] <- list(runtime_seconds=z$runtime_seconds,n_dim=e$n.dim,warnings=z$warnings,
    item_assignments=data.frame(item_id=names(x),community=unname(comm)),
    reverse=tabs(comm,ifelse(meta$reverse_keyed,'reverse','forward')),scale=tabs(comm,meta$scale),
    somatic=tabs(comm,meta$somatic_label),interpersonal=tabs(comm,meta$interpersonal_label),
    reverse_enrichment=enrichment,
    anchors=list(same_community=unname(comm[match(anchors[1],names(x))]==comm[match(anchors[2],names(x))]),
      edge_weight=unname(net[anchors[1],anchors[2]]),top5_neighbors=neighbors))
  ega_objects[[metric]] <- comm
}
r <- cor(x,method='spearman',use='pairwise.complete.obs')
reference_r <- as.matrix(read.csv('inputs/cor_spearman.csv',row.names=1,check.names=FALSE))
stopifnot(max(abs(r-reference_r))<1e-12)
set.seed(seed)
pa <- timed(psych::fa.parallel(r,n.obs=nrow(x),fa='fa',plot=FALSE))
if(inherits(pa$value,'analysis_error')) stop(pa$value$message)
k <- pa$value$nfact
k_alt <- if(length(k)==1 && is.finite(k) && k>=3 && k<=6 && k!=3) k else 4L
bifactor <- list(); loads <- list()
for(nf in unique(c(3L,k_alt))) {
  set.seed(seed)
  z <- timed(psych::omega(r,nfactors=nf,n.obs=nrow(x),fm='minres',plot=FALSE))
  if(inherits(z$value,'analysis_error')) stop(z$value$message)
  o <- z$value; saveRDS(o,paste0('outputs/bifactor',nf,'.rds'))
  sl <- as.matrix(o$schmid$sl)
  loading_cols <- c('g',grep('^F[0-9]+',colnames(sl),value=TRUE))
  stopifnot(length(loading_cols)==nf+1)
  l <- sl[names(x),loading_cols,drop=FALSE]
  # Factor sign is arbitrary; align g to the positive published PC1 orientation.
  sign_flip <- cor(l[,'g'],meta$bridge_d_pc1)<0
  if(sign_flip) l[,'g'] <- -l[,'g']
  h2 <- rowSums(l^2)
  diagnostics <- list()
  for(f in loading_cols[-1]) {
    v <- l[,f]; group_means <- list()
    for(field in c('reverse_keyed','somatic_label','scale','interpersonal_label')) {
      group_means[[field]] <- do.call(rbind,lapply(split(seq_len(49),meta[[field]]),function(ix)
        data.frame(group=as.character(meta[[field]][ix[1]]),n=length(ix),mean_absolute_loading=mean(abs(v[ix])),mean_signed_loading=mean(v[ix]))))
    }
    high <- which(abs(v)>=.20)
    dominant <- which(max.col(abs(l[,-1,drop=FALSE]),ties.method='first')==match(f,loading_cols[-1]) & abs(v)>=.20)
    rev_share <- if(length(high)) mean(meta$reverse_keyed[high]) else 0
    diagnostics[[f]] <- list(group_means=group_means,
      high_items=data.frame(item_id=names(x)[high],loading=v[high],reverse_keyed=meta$reverse_keyed[high]),
      dominant_high_items=names(x)[dominant],reverse_share_among_high=rev_share,
      reverse_capture_among_high=if(sum(meta$reverse_keyed)) sum(meta$reverse_keyed[high])/sum(meta$reverse_keyed) else 0,
      primarily_reverse_keyed=length(high)>0 && rev_share>=.5 && rev_share>=2*mean(meta$reverse_keyed),
      criterion='At least 50% reverse items among |loading|>=0.20 and at least twice the overall reverse prevalence; descriptive threshold.')
  }
  bifactor[[paste0('factors_',nf)]] <- list(nfactors=nf,runtime_seconds=z$runtime_seconds,warnings=z$warnings,
    omega_h=o$omega_h,omega_t=o$omega.tot,alpha=o$alpha,ECV=sum(l[,'g']^2)/sum(l^2),
    g_sign_flipped=sign_flip,pc1_pearson=cor(l[,'g'],meta$bridge_d_pc1),pc1_spearman=cor(l[,'g'],meta$bridge_d_pc1,method='spearman'),
    heywood_items=names(x)[h2>=1],ultra_heywood_items=names(x)[h2>1+1e-8],max_communality=max(h2),
    convergence_note='Inspect captured warnings and raw psych object; no universal convergence flag exists for omega.',
    specific_factors=diagnostics,anchors=data.frame(item_id=anchors,l[anchors,,drop=FALSE],row.names=NULL),
    loadings=data.frame(item_id=names(x),l,row.names=NULL))
  loads[[as.character(nf)]] <- l
}
bootstrap <- list(status='skipped',reason='Primary EGA runtime >=180 seconds')
if('--skip-bootstrap' %in% commandArgs(TRUE)) bootstrap <- list(status='skipped',reason='Explicit --skip-bootstrap smoke run')
if(ega_results$spearman$runtime_seconds < 180 && !('--skip-bootstrap' %in% commandArgs(TRUE))) {
  file.create('outputs/bootstrap.log','outputs/bootstrap_errors.log')
  start <- proc.time()[['elapsed']]
  boot_status <- tryCatch(system2(file.path(R.home('bin'),if(.Platform$OS.type=='windows') 'Rscript.exe' else 'Rscript'),
      c('run_granwald_r_comparison.R','--bootstrap'),stdout='outputs/bootstrap.log',stderr='outputs/bootstrap_errors.log',timeout=180),error=function(e) -1L)
  bootstrap <- list(status=if(boot_status==0) 'completed' else 'failed_or_timeout',exit_status=boot_status,
    runtime_seconds=unname(proc.time()[['elapsed']]-start),iter=500,timeout_seconds=180,seed=seed,
    type='parametric (bootEGA default)',reason=if(boot_status==0) '' else 'See bootstrap.log and bootstrap_errors.log')
  if(boot_status==0) {
    b <- readRDS('outputs/bootstrap_raw.rds')
    bootstrap$dimension_frequency <- as.data.frame(table(b$boot.ndim))
    bootstrap$dimension_stability <- mean(b$boot.ndim==ega_results$spearman$n_dim)
    ist <- EGAnet::itemStability(b,IS.plot=FALSE)
    saveRDS(ist,'outputs/item_stability.rds')
    replication <- unlist(ist$item.stability$empirical.dimensions)
    if(!length(replication)) replication <- unlist(ist$item.replication)
    if(!length(replication)) stop('Cannot extract item replication; inspect item_stability.rds')
    bootstrap$item_replication <- replication
    bootstrap$item_replication_median <- median(replication)
    bootstrap$item_replication_range <- range(replication)
  }
}
output <- meta[,c('item_id','scale','reverse_keyed','somatic_label',paste0('bridge_d_pc',1:4))]
output$ega_spearman_comm <- unname(ega_objects$spearman)
output$ega_auto_comm <- unname(ega_objects$cor_auto)
for(j in 1:4) output[[c('bifactor3_g','bifactor3_f1','bifactor3_f2','bifactor3_f3')[j]]] <- loads[['3']][,j]
stopifnot(nrow(output)==49,!anyNA(output))
write.csv(output,'outputs/item_assignments_comparison.csv',row.names=FALSE)
provenance <- jsonlite::read_json('inputs/provenance.json',simplifyVector=TRUE)
provenance$protected_file_hashes <- NULL
summary <- list(seed=seed,n=524,items=49,R=R.version.string,
  package_versions=setNames(lapply(required,function(p) as.character(packageVersion(p))),required),
  provenance=provenance,EGA=ega_results,parallel_analysis=list(suggested_factors=k,k_alt=k_alt,runtime_seconds=pa$runtime_seconds,warnings=pa$warnings),
  bifactor=bifactor,bootstrap=bootstrap,
  interpretation='PCA loadings, regularized network communities and Schmid-Leiman factors estimate different objects. Timings exclude common input preparation; historical runtime is unavailable. cor_auto is requested sensitivity, whereas installed EGAnet may default to auto.')
jsonlite::write_json(summary,'outputs/comparison_summary.json',auto_unbox=TRUE,pretty=TRUE,digits=16,na='null',null='null')
writeLines(capture.output(sessionInfo()),'outputs/sessionInfo.txt')
sink()
lines <- c('# Granwald R method comparison', '',
  paste('R:',R.version.string),paste('psych:',packageVersion('psych')),
  paste('EGAnet:',packageVersion('EGAnet')),'',
  '|Model|Dimensions or specific factors|Runtime (seconds)|','|---|---:|---:|')
for(metric in names(ega_results)) lines <- c(lines,paste0('|EGA ',metric,'|',ega_results[[metric]]$n_dim,'|',ega_results[[metric]]$runtime_seconds,'|'))
for(key in names(bifactor)) lines <- c(lines,paste0('|Bifactor ',key,'|',bifactor[[key]]$nfactors,'|',bifactor[[key]]$runtime_seconds,'|'))
lines <- c(lines,'','|Model|omega_h|omega_t|alpha|ECV|g-PC1 Pearson r|','|---|---:|---:|---:|---:|---:|')
for(key in names(bifactor)) {
  z <- bifactor[[key]]
  lines <- c(lines,paste0('|',key,'|',paste(signif(c(z$omega_h,z$omega_t,z$alpha,z$ECV,z$pc1_pearson),8),collapse='|'),'|'))
}
lines <- c(lines,'',paste('Bootstrap status:',bootstrap$status),
  'See comparison_summary.json for all cross-tabs, ARIs, loadings, anchor results and warnings.',
  'Timings describe different single-fit operations and exclude common input preparation. They are not end-to-end speed rankings.')
writeLines(lines,'outputs/comparison_summary.md')
cat('Completed: outputs/comparison_summary.md\n')
